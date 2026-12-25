#include "PlatformWindowsToastNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <objbase.h>
#include <notificationactivationcallback.h>
#include <stdlib.h>
#include <string.h>
#pragma comment(lib, "ole32.lib")

#define MAXIMUM_ANSWERS 16
#define MAXIMUM_ARGUMENTS 1024u
#define MAXIMUM_TYPED 16384u
#define CLASS_ID_UNITS 38
#define INPUT_UNITS 32

typedef struct answer {
    struct answer *next;
    uint32_t arguments;
    uint32_t typed;
    wchar_t units[];
} answer;

static const IID callback_id = { 0x53e31837, 0x6600, 0x4a81, { 0x93, 0x95, 0x75, 0xcf, 0xfe, 0x74, 0x6f, 0x94 } };
static const IID factory_id = { 0x00000001, 0x0000, 0x0000, { 0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46 } };
static const IID unknown_id = { 0x00000000, 0x0000, 0x0000, { 0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46 } };

static SRWLOCK lock = SRWLOCK_INIT;
static answer *first;
static int32_t waiting;
static wchar_t input_name[INPUT_UNITS + 1];
static void (*wake_app)(void);
static DWORD registration;
static CO_MTA_USAGE_COOKIE apartment;

static ULONG STDMETHODCALLTYPE callback_retain(INotificationActivationCallback *object) {
    (void)object;
    return 2;
}

static ULONG STDMETHODCALLTYPE callback_release(INotificationActivationCallback *object) {
    (void)object;
    return 1;
}

static HRESULT STDMETHODCALLTYPE callback_query(INotificationActivationCallback *object, REFIID identifier, void **result) {
    if (!result) return E_POINTER;
    *result = NULL;
    if (!IsEqualIID(identifier, &unknown_id) && !IsEqualIID(identifier, &callback_id)) return E_NOINTERFACE;
    *result = object;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE callback_activate(INotificationActivationCallback *object, LPCWSTR app, LPCWSTR arguments, const NOTIFICATION_USER_INPUT_DATA *data, ULONG count) {
    (void)object;
    (void)app;
    const wchar_t *typed = NULL;
    size_t arguments_length = arguments ? wcsnlen(arguments, MAXIMUM_ARGUMENTS + 1) : 0, typed_length = 0;
    void (*wake)(void) = NULL;
    AcquireSRWLockShared(&lock);
    for (ULONG index = 0; data && index < count && !typed; index++) {
        if (data[index].Key && data[index].Value && !wcscmp(data[index].Key, input_name)) typed = data[index].Value;
    }
    ReleaseSRWLockShared(&lock);
    if (typed) typed_length = wcsnlen(typed, MAXIMUM_TYPED + 1);
    if (!arguments_length || arguments_length > MAXIMUM_ARGUMENTS || typed_length > MAXIMUM_TYPED) return E_INVALIDARG;
    answer *received = malloc(sizeof(answer) + (arguments_length + typed_length) * sizeof(wchar_t));
    if (!received) return E_OUTOFMEMORY;
    received->next = NULL;
    received->arguments = (uint32_t)arguments_length;
    received->typed = (uint32_t)typed_length;
    memcpy(received->units, arguments, arguments_length * sizeof(wchar_t));
    if (typed_length) memcpy(received->units + arguments_length, typed, typed_length * sizeof(wchar_t));
    AcquireSRWLockExclusive(&lock);
    if (wake_app && waiting < MAXIMUM_ANSWERS) {
        answer **place = &first;
        while (*place) place = &(*place)->next;
        *place = received;
        waiting++;
        wake = wake_app;
    }
    ReleaseSRWLockExclusive(&lock);
    if (!wake) {
        free(received);
        return E_FAIL;
    }
    wake();
    return S_OK;
}

static INotificationActivationCallbackVtbl callback_table = { callback_query, callback_retain, callback_release, callback_activate };
static INotificationActivationCallback callback = { &callback_table };

static ULONG STDMETHODCALLTYPE factory_retain(IClassFactory *object) {
    (void)object;
    return 2;
}

static ULONG STDMETHODCALLTYPE factory_release(IClassFactory *object) {
    (void)object;
    return 1;
}

static HRESULT STDMETHODCALLTYPE factory_query(IClassFactory *object, REFIID identifier, void **result) {
    if (!result) return E_POINTER;
    *result = NULL;
    if (!IsEqualIID(identifier, &unknown_id) && !IsEqualIID(identifier, &factory_id)) return E_NOINTERFACE;
    *result = object;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE factory_create(IClassFactory *object, IUnknown *outer, REFIID identifier, void **result) {
    (void)object;
    if (!result) return E_POINTER;
    *result = NULL;
    return outer ? CLASS_E_NOAGGREGATION : callback_query(&callback, identifier, result);
}

static HRESULT STDMETHODCALLTYPE factory_hold(IClassFactory *object, BOOL holds) {
    (void)object;
    (void)holds;
    return S_OK;
}

static IClassFactoryVtbl factory_table = { factory_query, factory_retain, factory_release, factory_create, factory_hold };
static IClassFactory factory = { &factory_table };

typedef struct {
    CLSID class_id;
    DWORD registration;
    HRESULT status;
} request;

static DWORD WINAPI register_class(void *parameter) {
    request *wanted = parameter;
    wanted->status = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(wanted->status)) return 0;
    wanted->status = CoRegisterClassObject(&wanted->class_id, (IUnknown *)&factory, CLSCTX_LOCAL_SERVER, REGCLS_MULTIPLEUSE, &wanted->registration);
    CoUninitialize();
    return 0;
}

int32_t platform_windows_toast_answers_start(const uint16_t *class_id, int32_t class_id_length, const uint16_t *input, int32_t input_length, void (*wake)(void)) {
    wchar_t text[CLASS_ID_UNITS + 1] = { 0 };
    request wanted = { .status = E_FAIL };
    if (!class_id || class_id_length != CLASS_ID_UNITS || !input || input_length < 1 || input_length > INPUT_UNITS || !wake) return E_INVALIDARG;
    memcpy(text, class_id, CLASS_ID_UNITS * sizeof(wchar_t));
    HRESULT status = IIDFromString(text, &wanted.class_id);
    if (FAILED(status)) return status;
    AcquireSRWLockExclusive(&lock);
    BOOL is_free = !wake_app;
    if (is_free) {
        memcpy(input_name, input, (size_t)input_length * sizeof(wchar_t));
        input_name[input_length] = 0;
        wake_app = wake;
    }
    ReleaseSRWLockExclusive(&lock);
    if (!is_free) return CO_E_OBJISREG;
    status = CoIncrementMTAUsage(&apartment);
    if (SUCCEEDED(status)) {
        HANDLE thread = CreateThread(NULL, 0, register_class, &wanted, 0, NULL);
        if (thread) {
            WaitForSingleObject(thread, INFINITE);
            CloseHandle(thread);
        }
        status = wanted.status;
        if (FAILED(status)) CoDecrementMTAUsage(apartment);
    }
    registration = wanted.registration;
    if (FAILED(status)) {
        AcquireSRWLockExclusive(&lock);
        wake_app = NULL;
        ReleaseSRWLockExclusive(&lock);
    }
    return status;
}

int32_t platform_windows_toast_answers_take(platform_windows_toast_answer *result, uint16_t *arguments, int32_t arguments_capacity, uint16_t *typed, int32_t typed_capacity) {
    if (!result || !arguments || arguments_capacity < (int32_t)MAXIMUM_ARGUMENTS || !typed || typed_capacity < (int32_t)MAXIMUM_TYPED) return -1;
    AcquireSRWLockExclusive(&lock);
    answer *taken = first;
    if (taken) {
        first = taken->next;
        waiting--;
    }
    ReleaseSRWLockExclusive(&lock);
    if (!taken) return 0;
    memcpy(arguments, taken->units, taken->arguments * sizeof(wchar_t));
    memcpy(typed, taken->units + taken->arguments, taken->typed * sizeof(wchar_t));
    result->arguments = (int32_t)taken->arguments;
    result->typed = (int32_t)taken->typed;
    free(taken);
    return 1;
}

void platform_windows_toast_answers_stop(void) {
    AcquireSRWLockExclusive(&lock);
    BOOL was_started = wake_app != NULL;
    answer *left = first;
    first = NULL;
    waiting = 0;
    wake_app = NULL;
    ReleaseSRWLockExclusive(&lock);
    while (left) {
        answer *next = left->next;
        free(left);
        left = next;
    }
    if (!was_started) return;
    CoRevokeClassObject(registration);
    CoDecrementMTAUsage(apartment);
}
#endif
