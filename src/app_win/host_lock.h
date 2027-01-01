#pragma once
#include <windows.h>

/* Take the host lock before reading the maintenance flag. Setup sets the flag
   before checking the lock. Whichever operation starts second must back off. */
static DWORD acquire_host_lock(void)
{
    HANDLE mutex = CreateMutexW(NULL, FALSE, L"Global\\AppSandboxCoreHost");
    DWORD error = GetLastError();
    if (!mutex) return error;
    if (error != ERROR_ALREADY_EXISTS) {
        DWORD value = 0, bytes = sizeof(value);
        error = RegGetValueW(HKEY_LOCAL_MACHINE,
            L"SOFTWARE\\AppSandbox\\Installer\\Maintenance", L"Active",
            RRF_RT_REG_DWORD | RRF_SUBKEY_WOW6464KEY, NULL, &value, &bytes);
        if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND)
            return ERROR_SUCCESS; /* Keep the mutex until process exit. */
        if (error == ERROR_SUCCESS) error = ERROR_INSTALL_ALREADY_RUNNING;
    }
    CloseHandle(mutex);
    return error;
}

static const wchar_t *host_lock_message(DWORD error)
{
    if (error == ERROR_ALREADY_EXISTS)
        return L"AppSandbox is already running (the app window or headless daemon).";
    if (error == ERROR_INSTALL_ALREADY_RUNNING)
        return L"AppSandbox setup is in progress. Wait for setup to finish. "
               L"If setup was interrupted, run the installer again.";
    return L"Windows could not verify exclusive access to AppSandbox.";
}
