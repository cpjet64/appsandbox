/* The viewer fixture includes the production Win32 procedures. Replace only hardware
   discovery, the USB controller count, and the host speaker endpoint. */
static VmInstance peripheral_vm;
static int usb_count;
static LONG usb_jobs;
static LONG playback_attempts;

static VmInstance *fixture_vm(UINT64 id)
{
    return id == 42 ? &peripheral_vm : NULL;
}

static int fixture_usb(VmInstance *vm, UsbSelection *items, BOOL *storage)
{
    (void)items;
    (void)storage;
    return vm == &peripheral_vm ? usb_count : -2;
}

static UINT fixture_devices(UsbSelection *items, UINT capacity, const wchar_t *device_id)
{
    (void)device_id;
    check(capacity >= 2, "USB enumeration capacity");
    items[0] = (UsbSelection){.device_id=L"usb-0000000000000001", .name=L"Test gamepad"};
    items[1] = (UsbSelection){.device_id=L"usb-0000000000000002", .name=L"Test drive", .storage=TRUE};
    return 2;
}

static HRESULT fixture_set_usb(VmInstance *vm, UINT64 session, BOOL connect, const wchar_t *device_id, BOOL force)
{
    check(vm == &peripheral_vm && session == 19 && connect && !force, "USB connect request");
    check(!wcscmp(device_id, L"usb-0000000000000001"), "selected USB device identity");
    InterlockedIncrement(&usb_jobs);
    return S_OK;
}

static void verify_usb_selection(VmDisplayIdd *d)
{
    MSG msg;
    vm_display_idd_select_option(d, d->usb_menu, IDM_USB_AVAILABLE + 16, 0);
    check(!PeekMessageW(&msg, d->hwnd, WM_IDD_USB_SELECT, WM_IDD_USB_SELECT, PM_REMOVE),
          "disabled storage selection blocked");
    vm_display_idd_select_option(d, d->usb_menu, IDM_USB_AVAILABLE, 0);
    check(PeekMessageW(&msg, d->hwnd, WM_IDD_USB_SELECT, WM_IDD_USB_SELECT, PM_REMOVE), "queued USB selection");
    LONG_PTR previous = SetWindowLongPtrW(d->hwnd, GWLP_USERDATA, (LONG_PTR)d);
    DispatchMessageW(&msg);
    SetWindowLongPtrW(d->hwnd, GWLP_USERDATA, previous);
    ULONGLONG limit = GetTickCount64() + 3000;
    while (!PeekMessageW(&msg, d->hwnd, WM_IDD_USB_RESULT, WM_IDD_USB_RESULT, PM_REMOVE)) {
        check(GetTickCount64() < limit, "USB controller completed the request");
        Sleep(10);
    }
    check(msg.lParam == S_OK && usb_jobs == 1 && d->usb_changing, "ordinary USB reaches controller");
    d->usb_changing = FALSE;
}

static void verify_usb_controls(void)
{
    VmDisplayIdd d = {.vm_id=42, .usb_menu=CreatePopupMenu(), .open=TRUE, .usb_session=19, .hwnd=viewer.hwnd};
    AsbMicrophoneStatus mic = {0};
    check(d.usb_menu != NULL, "USB menu");
    check(LOWORD(idd_sharing_state(&d, mic)) & ASB_VIEWER_USB, "USB toolbar without safe eject");
    for (int eject=0; eject<=1; ++eject) {
        peripheral_vm.usb_eject_supported = eject;
        usb_menu(d.usb_menu, d.vm_id);
        UINT peripheral = GetMenuState(d.usb_menu, IDM_USB_AVAILABLE, MF_BYCOMMAND);
        UINT storage = GetMenuState(d.usb_menu, IDM_USB_AVAILABLE + 16, MF_BYCOMMAND);
        check(peripheral != (UINT)-1 && !(peripheral & MFS_DISABLED), "non-storage USB selectable");
        check(storage != (UINT)-1 && !(storage & MFS_DISABLED) == eject, "storage safe-eject gate");
        if (!eject) verify_usb_selection(&d);
    }
    d.usb_changing = TRUE;
    check(!(LOWORD(idd_sharing_state(&d, mic)) & ASB_VIEWER_USB), "USB operation busy");
    d.usb_changing = FALSE;
    usb_count = -2;
    check(!(LOWORD(idd_sharing_state(&d, mic)) & ASB_VIEWER_USB), "USB controller missing");
    DestroyMenu(d.usb_menu);
    puts("PASS: USB toolbar and native menu for older/newer agents, storage safe eject and unavailable controller");
}

static HRESULT fixture_no_speaker(REFCLSID cls, IUnknown *outer, DWORD context, REFIID iid, void **object)
{
    (void)cls; (void)outer; (void)context; (void)iid;
    *object = NULL;
    InterlockedIncrement(&playback_attempts);
    return HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
}

static SOCKET loopback_peer(SOCKET *host)
{
    struct sockaddr_in address = {0};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int length = sizeof(address);
    SOCKET listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    check(listener != INVALID_SOCKET, "loopback listener");
    check(!bind(listener, (const struct sockaddr *)&address, length) && !listen(listener, 1), "loopback listen");
    check(!getsockname(listener, (struct sockaddr *)&address, &length), "loopback port");
    SOCKET peer = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    check(peer != INVALID_SOCKET && !connect(peer, (const struct sockaddr *)&address, length), "loopback connect");
    *host = accept(listener, NULL, NULL);
    check(*host != INVALID_SOCKET, "loopback accept");
    closesocket(listener);
    DWORD timeout = 4000;
    check(!setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, (const char *)&timeout, sizeof(timeout)), "loopback timeout");
    return peer;
}

typedef struct {
    VmDisplayIdd viewer;
    AsbAudioSession session;
} AudioFixture;

static DWORD WINAPI fixture_audio_reader(void *arg)
{
    AudioFixture *f = arg;
    idd_receive_audio(&f->viewer, &f->session);
    return 0;
}

static void peer_send(SOCKET s, const void *data, int size)
{
    check(send(s, data, size, 0) == size, "guest audio send");
}

static void peer_read(SOCKET s, void *data, int size)
{
    int position = 0;
    while (position < size) {
        int n = recv(s, (char *)data + position, size - position, 0);
        check(n > 0, "guest audio receive");
        position += n;
    }
}

static void verify_microphone_transport(void)
{
    WSADATA wsa;
    check(!WSAStartup(MAKEWORD(2,2), &wsa), "Winsock startup");
    SOCKET host;
    SOCKET guest = loopback_peer(&host);
    AudioFixture f = {.viewer={.vm_id=42}};
    AudioHeader header = {AUDIO_HEADER_MAGIC, ASB_MIC_RATE, 1, 16, 1, 2};
    peer_send(guest, &header, sizeof(header));
    check(asb_audio_open(&f.session, 42, host, &f.viewer), "channel 4 header");
    uint32_t frame;
    peer_read(guest, &frame, sizeof(frame));
    check(frame == ASB_MIC_PROBE, "opening mic probe");
    HANDLE reader = CreateThread(NULL, 0, fixture_audio_reader, &f, 0, NULL);
    check(reader != NULL, "audio reader thread");
    fd_set reads;
    FD_ZERO(&reads);
    FD_SET(guest, &reads);
    struct timeval quiet = {1, 250000};
    check(select(0, &reads, NULL, NULL, &quiet) == 0, "no repeated probes for a playback-only guest");
    const uint32_t replies[] = {ASB_MIC_UNAVAILABLE, 2};
    int16_t silence = 0;
    peer_send(guest, replies, sizeof(replies));
    peer_send(guest, &silence, sizeof(silence));
    peer_read(guest, &frame, sizeof(frame));
    check(frame == ASB_MIC_PROBE && playback_attempts > 0, "re-probe after guest driver and host speaker unavailable");
    frame = ASB_MIC_READY;
    peer_send(guest, &frame, sizeof(frame));
    AsbMicrophoneStatus mic;
    ULONGLONG deadline = GetTickCount64() + 3000;
    do {
        mic = asb_mic_status(42);
        if (mic.supported) break;
        Sleep(10);
    } while (GetTickCount64() < deadline);
    check(mic.connected && mic.supported && !mic.error && !mic.enabled && !mic.authorized && !mic.active,
          "late mic readiness without enabling physical capture");
    int16_t pcm[ASB_MIC_FRAMES], received[ASB_MIC_FRAMES];
    for (UINT i=0; i<ARRAYSIZE(pcm); ++i) pcm[i] = (int16_t)i;
    check(!asb_mic_inject(42, pcm, sizeof(pcm), 0, 1), "synthetic mic samples");
    peer_read(guest, &frame, sizeof(frame));
    check(frame == (ASB_MIC_FINAL | sizeof(pcm)), "mic wire frame length and final flag");
    peer_read(guest, received, sizeof(received));
    check(!memcmp(received, pcm, sizeof(pcm)), "mic PCM round trip");
    shutdown(guest, SD_BOTH);
    closesocket(guest);
    check(WaitForSingleObject(reader, 5000) == WAIT_OBJECT_0, "reader exits on guest disconnect");
    CloseHandle(reader);
    asb_audio_close(&f.session);
    closesocket(host);
    check(!asb_mic_status(42).connected, "mic disconnected");
    WSACleanup();
    puts("PASS: duplex microphone, playback-only guest, delayed driver readiness, missing speaker and exact PCM");
}
