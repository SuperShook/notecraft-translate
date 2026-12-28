// Copyright (C) Microsoft Corporation. All rights reserved.

#pragma once

#include <windows.h>
#include <WinMLServer.h>

// One definition per binary, shared by C and C++, matching the pattern MIDL
// emits for interface IIDs. __declspec(selectany) lets the definition appear in
// every translation unit that includes this header while the linker folds them
// into a single object, so address comparison is meaningful and a translation
// unit that does not reference it does not warn.
EXTERN_C __declspec(selectany) const CLSID WINML_SERVER_ACTIVATION_CLASS_ID = {
    0x68eb97c9,
    0x55f8,
    0x4c9a,
    {0x85, 0xd1, 0x2d, 0xa6, 0x31, 0x4f, 0x8b, 0x64}};

static inline WINML_SERVER_OPTIONS WinMLMakeDefaultServerOptions(void)
{
    WINML_SERVER_OPTIONS options = {0};
    options.port = 0;
    options.maximumModels = 8;
    options.maximumActiveRequests = 4;
    options.maximumQueuedRequestsPerModel = 8;
    options.queueWaitTimeoutMilliseconds = 30000;
    options.readTimeoutMilliseconds = 30000;
    options.writeTimeoutMilliseconds = 30000;
    options.keepAliveMaximumRequests = 16;
    options.maximumRequestBodyBytes = 1024ull * 1024ull;
    options.maximumMessages = 128;
    options.maximumTools = 128;
    options.maximumToolCallsPerMessage = 64;
    options.maximumSchemaBytes = 512 * 1024;
    options.maximumCompletionTokens = 4096;
    options.maximumResponseBytes = 4ull * 1024ull * 1024ull;
    options.maximumSseEventBytes = 256 * 1024;
    options.enableDiagnostics = FALSE;

    // Image ingestion bounds. Sized so the default is self-consistent: the
    // base64 form of an image at this bound still fits the default request body
    // limit. A host serving larger images raises both together.
    options.maximumImagesPerRequest = 4;
    options.maximumImageBytes = 512 * 1024;
    options.maximumImagePixels = 16 * 1024 * 1024;
    return options;
}

#ifndef __cplusplus

typedef HRESULT(STDAPICALLTYPE* WINML_SERVER_GET_CLASS_OBJECT)(
    REFCLSID,
    REFIID,
    void**);

// Loads WinMLServer.dll and creates a server from it.
//
// On success the module reference is transferred to the caller. The server's
// code lives in that module, so the caller must release the server first and
// call FreeLibrary on *module only afterwards. Unloading first leaves the
// server's vtable pointing at unmapped code, which surfaces as an unrelated
// crash in a Release build.
//
// On failure both out-parameters are NULL and no module reference is retained.
static inline HRESULT WinMLLoadServer(
    const WINML_SERVER_OPTIONS* options,
    _Outptr_result_nullonfailure_ IWinMLServer** server,
    _Outptr_result_nullonfailure_ HMODULE* module)
{
    if (server == NULL || module == NULL)
    {
        return E_POINTER;
    }

    *server = NULL;
    *module = NULL;
    if (options == NULL)
    {
        return E_POINTER;
    }

    HMODULE loaded = LoadLibraryExW(
        L"WinMLServer.dll",
        NULL,
        LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    if (loaded == NULL)
    {
        DWORD error = GetLastError();
        if (error == ERROR_SUCCESS)
        {
            error = ERROR_MOD_NOT_FOUND;
        }

        return HRESULT_FROM_WIN32(error);
    }

    WINML_SERVER_GET_CLASS_OBJECT getClassObject =
        (WINML_SERVER_GET_CLASS_OBJECT)GetProcAddress(
            loaded,
            "DllGetClassObject");
    if (getClassObject == NULL)
    {
        FreeLibrary(loaded);
        return HRESULT_FROM_WIN32(ERROR_PROC_NOT_FOUND);
    }

    IWinMLServerFactory* factory = NULL;
    HRESULT result = getClassObject(
        &WINML_SERVER_ACTIVATION_CLASS_ID,
        &IID_IWinMLServerFactory,
        (void**)&factory);
    if (SUCCEEDED(result))
    {
        result = factory->lpVtbl->CreateServer(
            factory,
            options,
            server);
        factory->lpVtbl->Release(factory);
    }

    if (FAILED(result))
    {
        FreeLibrary(loaded);
        return result;
    }

    *module = loaded;
    return S_OK;
}

#endif
