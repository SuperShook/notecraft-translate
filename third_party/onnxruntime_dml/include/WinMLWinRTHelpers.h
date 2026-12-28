// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLWinRTHelpers.h -- WinRT IMemoryBufferReference to WinML tensor conversion
//
// Standalone helper with no ORT dependency.
// This header requires C++/WinRT projections. The helper function is only
// available when winrt/Windows.Foundation.h has been included by the consumer.

#pragma once

#ifndef WINML_WINRT_HELPERS_H
#define WINML_WINRT_HELPERS_H

#include <windows.foundation.h>
#include <robuffer.h>
#include <WinMLRuntime.h>
#include <WinMLTensorFactory.h>

struct IWinMLTensor;
struct WINML_TENSOR_DESC;

#ifdef WINRT_Windows_Foundation_H

inline HRESULT
WinMLCreateTensorFromMemoryBuffer(_In_ const WINML_TENSOR_DESC* desc,
                                  _In_ winrt::Windows::Foundation::IMemoryBufferReference const& bufferRef,
                                  _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!desc || !tensor)
    {
        return E_POINTER;
    }

    *tensor = nullptr;

    // Get buffer pointer via IMemoryBufferByteAccess
    auto byteAccess = bufferRef.as<::Windows::Foundation::IMemoryBufferByteAccess>();
    BYTE* dataPtr = nullptr;
    UINT32 capacity = 0;
    HRESULT hr = byteAccess->GetBuffer(&dataPtr, &capacity);
    if (FAILED(hr))
    {
        return hr;
    }

    winrt::com_ptr<IWinMLRuntime> runtime;
    hr = WinMLCreateRuntime(
        __uuidof(IWinMLRuntime),
        reinterpret_cast<void**>(runtime.put()));
    if (FAILED(hr))
    {
        return hr;
    }

    winrt::com_ptr<IWinMLExecutionTarget> target;
    hr = runtime->CreateCpuExecutionTarget(target.put());
    if (FAILED(hr))
    {
        return hr;
    }

    winrt::com_ptr<IWinMLRawTensorFactory> factory;
    hr = target->QueryInterface(
        __uuidof(IWinMLRawTensorFactory),
        factory.put_void());
    if (FAILED(hr))
    {
        return hr;
    }

    return factory->CreateTensor(
        desc,
        dataPtr,
        static_cast<UINT64>(capacity),
        tensor);
}

#endif // WINRT_Windows_Foundation_H

#endif // WINML_WINRT_HELPERS_H
