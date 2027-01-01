#include <windows.h>
#include <wchar.h>
#include <string.h>
#include "update_monitor.h"

/* Only the interactive desktop user may execute an adjacent portable helper.
   The VM host has elevated privileges and can live in a user-writable folder. */
static BOOL desktop_user_token(HANDLE token, DWORD session)
{
    struct { TOKEN_MANDATORY_LABEL label; BYTE storage[SECURITY_MAX_SID_SIZE]; } level;
    TOKEN_ELEVATION elevation;
    DWORD length, token_session, ui_access;
    if (!GetTokenInformation(token, TokenElevation, &elevation, sizeof(elevation), &length) ||
        elevation.TokenIsElevated ||
        !GetTokenInformation(token, TokenSessionId, &token_session, sizeof(token_session), &length) ||
        token_session != session ||
        !GetTokenInformation(token, TokenUIAccess, &ui_access, sizeof(ui_access), &length) || ui_access ||
        !GetTokenInformation(token, TokenIntegrityLevel, &level, sizeof(level), &length)) return FALSE;
    PSID sid = level.label.Label.Sid;
    if (!IsValidSid(sid) || !*GetSidSubAuthorityCount(sid)) return FALSE;
    DWORD rid = *GetSidSubAuthority(sid, *GetSidSubAuthorityCount(sid) - 1);
    return rid >= SECURITY_MANDATORY_MEDIUM_RID && rid < SECURITY_MANDATORY_HIGH_RID;
}

static HANDLE open_desktop_token(void)
{
    DWORD session, pid = 0;
    HWND desktop = GetShellWindow();
    if (!desktop || !GetWindowThreadProcessId(desktop, &pid) ||
        !ProcessIdToSessionId(GetCurrentProcessId(), &session)) return NULL;
    HANDLE shell = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!shell) return NULL;
    HANDLE original = NULL, primary = NULL;
    if (OpenProcessToken(shell, TOKEN_QUERY | TOKEN_DUPLICATE, &original)) {
        if (desktop_user_token(original, session))
            DuplicateTokenEx(original, TOKEN_QUERY | TOKEN_DUPLICATE | TOKEN_ASSIGN_PRIMARY,
                             NULL, SecurityImpersonation, TokenPrimary, &primary);
        CloseHandle(original);
    }
    CloseHandle(shell);
    return primary;
}

void start_gui_update_monitor(void)
{
    wchar_t launcher[32768], system_dir[MAX_PATH], command[96];
    static const wchar_t name[] = L"AppSandboxLauncher.exe";
    DWORD length = GetModuleFileNameW(NULL, launcher, ARRAYSIZE(launcher));
    if (!length || length >= ARRAYSIZE(launcher)) return;
    wchar_t *leaf = wcsrchr(launcher, L'\\');
    if (!leaf || (size_t)(launcher + ARRAYSIZE(launcher) - (leaf + 1)) < ARRAYSIZE(name)) return;
    memcpy(leaf + 1, name, sizeof(name));
    DWORD attributes = GetFileAttributesW(launcher);
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return;
    length = GetSystemDirectoryW(system_dir, ARRAYSIZE(system_dir));
    if (!length || length >= ARRAYSIZE(system_dir)) return;
    if (swprintf_s(command, ARRAYSIZE(command), L"AppSandboxLauncher.exe --monitor %lu", GetCurrentProcessId()) < 0) return;
    HANDLE token = open_desktop_token();
    if (!token) return;
    STARTUPINFOW startup = {sizeof(startup)};
    PROCESS_INFORMATION process = {0};
    startup.dwFlags = STARTF_USESHOWWINDOW;
    startup.wShowWindow = SW_HIDE;
    if (CreateProcessWithTokenW(token, LOGON_WITH_PROFILE, launcher, command, CREATE_NO_WINDOW,
                                NULL, system_dir, &startup, &process)) {
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
    }
    CloseHandle(token);
}
