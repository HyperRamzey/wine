#include <windows.h>
#include <stdio.h>
BOOL CALLBACK mon_cb(HMONITOR m, HDC h, LPRECT r, LPARAM l) {
    MONITORINFOEXW mi; mi.cbSize = sizeof(mi);
    GetMonitorInfoW(m, (MONITORINFO*)&mi);
    printf("monitor rc=(%d,%d,%d,%d) work=(%d,%d,%d,%d) primary=%d name=%ls\n",
        r->left, r->top, r->right, r->bottom, mi.rcWork.left, mi.rcWork.top,
        mi.rcWork.right, mi.rcWork.bottom, (mi.dwFlags & MONITORINFOF_PRIMARY) ? 1 : 0, mi.szDevice);
    fflush(stdout); return TRUE;
}
int main(void) {
    DISPLAY_DEVICEW dd; dd.cb = sizeof(dd); int n = 0;
    while (EnumDisplayDevicesW(NULL, n, &dd, 0)) {
        printf("device %d: %ls state=%08x\n", n, dd.DeviceName, dd.StateFlags); fflush(stdout); n++;
    }
    printf("EnumDisplayDevices count=%d\n", n);
    printf("SM_CXSCREEN=%d SM_CYSCREEN=%d\n", GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
    printf("EnumDisplayMonitors:\n"); EnumDisplayMonitors(NULL, NULL, mon_cb, 0);
    HWND hw = CreateWindowExA(0, "STATIC", "probe", 0, 100, 100, 200, 100, HWND_DESKTOP, NULL, NULL, NULL);
    printf("MonitorFromWindow=%p\n", (void*)MonitorFromWindow(hw, MONITOR_DEFAULTTONEAREST));
    fflush(stdout); return 0;
}
