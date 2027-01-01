#include "../../src/backend_win/agent_overlay.c"

static HRESULT STDMETHODCALLTYPE record_overlay_message(ICoreWebView2 *webview, LPCWSTR json)
{
    (void)webview;
    (void)json;
    return S_OK;
}

AgentOverlay *mouse_test_overlay(HWND parent, HWND render)
{
    static ICoreWebView2Vtbl methods = {.PostWebMessageAsJson=record_overlay_message};
    static ICoreWebView2 webview = {.lpVtbl=&methods};
    static AgentOverlay overlay;
    overlay.ready=TRUE;
    overlay.notify=parent;
    overlay.render=render;
    overlay.webview=&webview;
    overlay.dpi=1;
    overlay.bar_height=30;
    SetRect(&overlay.toolbar_bounds,70,80,100,110);
    return &overlay;
}
