/* Hidden Win32 windows use the production IDD procedures on a private desktop. */
#include "../../src/backend_win/headless_vm.h"
#include "../../src/backend_win/usb_device.h"
#include <objbase.h>
#include <stdio.h>
#include <stdlib.h>

static DWORD capture_packet(AsbInputSession *session, BOOL agent, UINT32 generation, const InputPacket *packet)
{
    return asb_input_router_send((AsbInputRouter *)session, agent, generation, packet);
}

static VmInstance *fixture_vm(UINT64);
static int fixture_usb(VmInstance *, UsbSelection *, BOOL *);
static HRESULT fixture_set_usb(VmInstance *, UINT64, BOOL, const wchar_t *, BOOL);
static UINT fixture_devices(UsbSelection *, UINT, const wchar_t *);
static HRESULT fixture_no_speaker(REFCLSID, IUnknown *, DWORD, REFIID, void **);
#define asb_find_vm_by_id fixture_vm
#define hcs_get_usb fixture_usb
#define hcs_set_usb fixture_set_usb
#define usb_device_list fixture_devices
#define CoCreateInstance fixture_no_speaker
#define asb_input_send capture_packet
#include "../../src/backend_win/vm_display_idd.c"

void verify_guest(const InputPacket *, size_t, const MOUSEINPUT *, size_t);
AgentOverlay *mouse_test_overlay(HWND parent, HWND render);
static InputPacket packets[128];
static size_t count;
static VmDisplayIdd viewer;
static AsbInputRouter router;

static void start_stream(void)
{
    packets[0]=(InputPacket){INPUT_MAGIC, INPUT_MOUSE_QUERY, INPUT_MOUSE_NORMALIZED_VERSION, 1, 0};
    count=1;
}

static void check(int ok, const char *message)
{
    if (!ok) { fprintf(stderr, "viewer: %s (%lu)\n", message, GetLastError()); exit(1); }
}

#include "peripheral_viewer_cases.h"

static int emit_packet(void *context, const InputPacket *packet)
{
    (void)context;
    check(count < ARRAYSIZE(packets), "too many packets");
    packets[count++] = *packet;
    return 1;
}

static LRESULT CALLBACK parent_proc(HWND window, UINT msg, WPARAM wp, LPARAM lp)
{
    if ((msg >= WM_MOUSEFIRST && msg <= WM_MOUSELAST) || msg == WM_MOUSELEAVE ||
        msg == WM_CAPTURECHANGED || msg == WM_ENTERMENULOOP || msg == WM_ACTIVATE || msg == WM_IDD_USB_SELECT)
        return idd_wnd_proc(window, msg, wp, lp);
    return DefWindowProcW(window, msg, wp, lp);
}

static void setup_windows(void)
{
    wchar_t name[64];
    swprintf_s(name, ARRAYSIZE(name), L"AppSandboxMouseProbe-%lu", GetCurrentProcessId());
    HDESK desk = CreateDesktopW(name, NULL, NULL, 0, GENERIC_ALL, NULL);
    check(desk && SetThreadDesktop(desk), "isolated desktop");
    HINSTANCE instance = GetModuleHandleW(NULL);
    WNDCLASSW wc = {.lpfnWndProc=parent_proc, .hInstance=instance, .lpszClassName=L"ProbeParent"};
    check(RegisterClassW(&wc), "parent class");
    wc.lpfnWndProc=idd_render_proc;
    wc.lpszClassName=L"ProbeChild";
    check(RegisterClassW(&wc), "child class");
    viewer.hwnd=CreateWindowW(L"ProbeParent", L"", WS_POPUP, 0, 0, 400, 330, NULL, NULL, instance, NULL);
    check(viewer.hwnd != NULL, "parent window");
    SetWindowLongPtrW(viewer.hwnd, GWLP_USERDATA, (LONG_PTR)&viewer);
    viewer.render_hwnd=CreateWindowW(L"ProbeChild", L"", WS_CHILD, 0, 30, 400, 300,
                                     viewer.hwnd, NULL, instance, NULL);
    check(viewer.render_hwnd != NULL, "render window");
    asb_input_router_init(&router, emit_packet, NULL);
    viewer.input=(AsbInputSession *)&router;
    viewer.bar_height=30;
    viewer.mouse_version=INPUT_MOUSE_NORMALIZED_VERSION;
    viewer.received_size=MAKELONG(400,300);
    viewer.cursor_visible=TRUE;
    SendMessageW(viewer.render_hwnd, WM_MOUSEMOVE, 0, MAKELPARAM(80,60));
    check(viewer.mouse_in, "mouse entered render window");
    start_stream();
}

static LRESULT button(UINT message, UINT key)
{
    return SendMessageW(viewer.render_hwnd, message, MAKEWPARAM(MK_SHIFT,key), MAKELPARAM(80,60));
}

static void verify_clicks_and_wheel(void)
{
    const UINT messages[][3] = {{WM_LBUTTONDOWN,WM_LBUTTONUP,0},{WM_RBUTTONDOWN,WM_RBUTTONUP,0},
        {WM_MBUTTONDOWN,WM_MBUTTONUP,0},{WM_XBUTTONDOWN,WM_XBUTTONUP,XBUTTON1},
        {WM_XBUTTONDOWN,WM_XBUTTONUP,XBUTTON2}};
    MOUSEINPUT expected[] = {{.dwFlags=MOUSEEVENTF_LEFTDOWN},{.dwFlags=MOUSEEVENTF_LEFTUP},
        {.dwFlags=MOUSEEVENTF_RIGHTDOWN},{.dwFlags=MOUSEEVENTF_RIGHTUP},
        {.dwFlags=MOUSEEVENTF_MIDDLEDOWN},{.dwFlags=MOUSEEVENTF_MIDDLEUP},
        {.dwFlags=MOUSEEVENTF_XDOWN,.mouseData=XBUTTON1},{.dwFlags=MOUSEEVENTF_XUP,.mouseData=XBUTTON1},
        {.dwFlags=MOUSEEVENTF_XDOWN,.mouseData=XBUTTON2},{.dwFlags=MOUSEEVENTF_XUP,.mouseData=XBUTTON2},
        {.dwFlags=MOUSEEVENTF_WHEEL,.mouseData=120},{.dwFlags=MOUSEEVENTF_WHEEL,.mouseData=(DWORD)-120}};
    for (UINT i=0;i<ARRAYSIZE(messages);++i) {
        size_t first=count;
        for (int j=0;j<2;++j) {
            LRESULT result=button(messages[i][j],messages[i][2]);
            check(result==(i>=3), "window result");
        }
        check(count==first+4, "move and button ordering");
        for (size_t j=first;j<count;j+=2) {
            check(packets[j].type==INPUT_MOUSE_MOVE && packets[j].param1==13189 &&
                  packets[j].param2==13216, "render position and toolbar offset");
            check(packets[j+1].type==INPUT_MOUSE_BUTTON && packets[j+1].param1==i &&
                  packets[j+1].param2==(j==first), "button wire ID and transition");
        }
    }
    POINT p={80,60};
    ClientToScreen(viewer.render_hwnd,&p);
    SendMessageW(viewer.render_hwnd,WM_MOUSEWHEEL,MAKEWPARAM(0,120),MAKELPARAM(p.x,p.y));
    SendMessageW(viewer.render_hwnd,WM_MOUSEWHEEL,MAKEWPARAM(0,-120),MAKELPARAM(p.x,p.y));
    size_t before=count;
    check(button(WM_XBUTTONDOWN,8)==TRUE && count==before,"unknown X selector");
    SendMessageW(viewer.hwnd,WM_XBUTTONDOWN,MAKEWPARAM(0,XBUTTON1),MAKELPARAM(80,10));
    check(count==before,"toolbar click leaked into guest");
    InputPacket invalid={INPUT_MAGIC,INPUT_MOUSE_BUTTON,99,1,0};
    emit_packet(NULL,&invalid);
    emit_packet(NULL,&(InputPacket){INPUT_MAGIC,INPUT_MOUSE_BUTTON,3,100,0});
    emit_packet(NULL,&(InputPacket){INPUT_MAGIC,INPUT_MOUSE_BUTTON,4,1,256});
    verify_guest(packets,count,expected,ARRAYSIZE(expected));
    InputPacket legacy[]={{INPUT_MAGIC,INPUT_MOUSE_BUTTON,3,1,0},{INPUT_MAGIC,INPUT_MOUSE_BUTTON,4,1,0}};
    verify_guest(legacy,ARRAYSIZE(legacy),NULL,0);
    puts("PASS: both thumb clicks, L/R/M, wheel +/-120, render coordinates, toolbar and legacy packets");
}

static void verify_releases(void)
{
    MOUSEINPUT expected[]={{.dwFlags=MOUSEEVENTF_XDOWN,.mouseData=XBUTTON1},
        {.dwFlags=MOUSEEVENTF_XDOWN,.mouseData=XBUTTON2},{.dwFlags=MOUSEEVENTF_XUP,.mouseData=XBUTTON1},
        {.dwFlags=MOUSEEVENTF_XUP,.mouseData=XBUTTON2}};
    enum { OUTSIDE, CAPTURE_LOSS, MENU, FOCUS_LOSS, TRANSFER, DISCONNECT };
    for (int scenario=OUTSIDE;scenario<=DISCONNECT;++scenario) {
        start_stream();
        asb_input_router_init(&router,emit_packet,NULL);
        viewer.mouse_in=TRUE;
        button(WM_XBUTTONDOWN,XBUTTON1);
        button(WM_XBUTTONDOWN,XBUTTON2);
        check(GetCapture()==viewer.render_hwnd,"render owns capture");
        if (scenario==OUTSIDE) {
            SendMessageW(viewer.render_hwnd,WM_MOUSELEAVE,0,0);
            button(WM_XBUTTONUP,XBUTTON1);
            check(GetCapture()==viewer.render_hwnd,"chord retains capture");
            button(WM_XBUTTONUP,XBUTTON2);
        } else if (scenario==CAPTURE_LOSS) {
            ReleaseCapture();
        } else if (scenario==MENU) {
            SendMessageW(viewer.hwnd,WM_ENTERMENULOOP,0,0);
        } else if (scenario==FOCUS_LOSS) {
            SendMessageW(viewer.hwnd,WM_ACTIVATE,WA_INACTIVE,0);
        } else if (scenario==TRANSFER) {
            check(asb_input_router_request(&router,1)==0,"ownership transfer");
        } /* DISCONNECT leaves both held when the guest reads EOF. */
        verify_guest(packets,count,expected,ARRAYSIZE(expected));
        if (scenario<TRANSFER) check(!viewer.mouse_buttons && !router.buttons && !GetCapture(),"button state cleanup");
        viewer.mouse_buttons=0;
        ReleaseCapture();
    }
    puts("PASS: chord release outside render, capture loss, menu entry, focus loss, ownership transfer, guest disconnect");
}

int main(void)
{
    setup_windows();
    verify_usb_controls();
    verify_microphone_transport();
    verify_clicks_and_wheel();
    verify_releases();
    viewer.agent_overlay=mouse_test_overlay(viewer.hwnd,viewer.render_hwnd);
    size_t before=count;
    button(WM_XBUTTONDOWN,XBUTTON1);
    SendMessageW(viewer.render_hwnd,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(160,100));
    SendMessageW(viewer.render_hwnd,WM_XBUTTONUP,MAKEWPARAM(MK_LBUTTON,XBUTTON1),MAKELPARAM(160,100));
    check(GetCapture()==viewer.render_hwnd,"overlay owns chord until last release");
    SendMessageW(viewer.render_hwnd,WM_LBUTTONUP,0,MAKELPARAM(160,100));
    check(!GetCapture() && before==count,"overlay chord leaked into guest or stranded capture");
    button(WM_XBUTTONDOWN,XBUTTON2);
    ReleaseCapture();
    SendMessageW(viewer.render_hwnd,WM_XBUTTONDOWN,MAKEWPARAM(0,XBUTTON1),MAKELPARAM(160,100));
    SendMessageW(viewer.render_hwnd,WM_XBUTTONUP,MAKEWPARAM(0,XBUTTON1),MAKELPARAM(160,100));
    check(count==before+4 && !GetCapture(),"overlay retained a button after capture loss");
    puts("PASS: overlay chord crossing into guest, overlay capture loss and subsequent guest click");
    DestroyWindow(viewer.render_hwnd);
    DestroyWindow(viewer.hwnd);
    return 0;
}
