#include "ToastClient.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <objbase.h>
#include <notificationactivationcallback.h>
#pragma comment(lib, "ole32.lib")

static const IID callback_id = { 0x53e31837, 0x6600, 0x4a81, { 0x93, 0x95, 0x75, 0xcf, 0xfe, 0x74, 0x6f, 0x94 } };

int32_t toast_client_answer(const uint16_t *class_id, const uint16_t *arguments, const uint16_t *key, const uint16_t *typed) {
    CLSID identifier;
    INotificationActivationCallback *callback = NULL;
    HRESULT status = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(status)) return status;
    status = IIDFromString((LPCOLESTR)class_id, &identifier);
    if (SUCCEEDED(status)) status = CoCreateInstance(&identifier, NULL, CLSCTX_LOCAL_SERVER, &callback_id, (void **)&callback);
    if (SUCCEEDED(status)) {
        NOTIFICATION_USER_INPUT_DATA data = { (LPCWSTR)key, (LPCWSTR)typed };
        status = INotificationActivationCallback_Activate(callback, L"org.telegram.probe", (LPCWSTR)arguments, typed ? &data : NULL, typed ? 1 : 0);
        INotificationActivationCallback_Release(callback);
    }
    CoUninitialize();
    return status;
}
#endif
