#pragma once

#include <windows.h>
#include "../core/protocol.h"

/* Translate between Win32's high-word XBUTTON selector and the wire IDs. */
static inline UINT win_mouse_button(UINT message, WPARAM keys)
{
    switch (message) {
    case WM_LBUTTONDOWN: case WM_LBUTTONUP: return INPUT_BTN_LEFT;
    case WM_RBUTTONDOWN: case WM_RBUTTONUP: return INPUT_BTN_RIGHT;
    case WM_MBUTTONDOWN: case WM_MBUTTONUP: return INPUT_BTN_MIDDLE;
    case WM_XBUTTONDOWN: case WM_XBUTTONUP:
        switch (GET_XBUTTON_WPARAM(keys)) {
        case XBUTTON1: return INPUT_BTN_X1;
        case XBUTTON2: return INPUT_BTN_X2;
        }
    }
    return INPUT_BTN_COUNT;
}

static inline BOOL win_mouse_button_down(UINT message)
{
    return message == WM_LBUTTONDOWN || message == WM_RBUTTONDOWN ||
           message == WM_MBUTTONDOWN || message == WM_XBUTTONDOWN;
}

static inline void win_capture_mouse_button(HWND render, UINT *held, UINT button, BOOL down)
{
    if (down) {
        *held |= 1u << button;
        if (render && GetCapture() != render) SetCapture(render);
    } else {
        *held &= ~(1u << button);
        if (!*held && render && GetCapture() == render) ReleaseCapture();
    }
}

static inline BOOL win_mouse_button_input(const InputPacket *packet, UINT mouse_version, MOUSEINPUT *mouse)
{
    BOOL down = packet->param2 != 0;
    switch (packet->param1) {
    case INPUT_BTN_LEFT:
        mouse->dwFlags = down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
        break;
    case INPUT_BTN_RIGHT:
        mouse->dwFlags = down ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP;
        break;
    case INPUT_BTN_MIDDLE:
        mouse->dwFlags = down ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP;
        break;
    case INPUT_BTN_X1: case INPUT_BTN_X2:
        /* Older, unnegotiated display DLLs put pixel X and Y in the button fields. */
        if (!mouse_version || packet->param2 > 1 || packet->param3) return FALSE;
        mouse->dwFlags = down ? MOUSEEVENTF_XDOWN : MOUSEEVENTF_XUP;
        mouse->mouseData = packet->param1 == INPUT_BTN_X1 ? XBUTTON1 : XBUTTON2;
        break;
    default:
        return FALSE;
    }
    return TRUE;
}
