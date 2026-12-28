// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensorGDI.h - GDI (HBITMAP) interop adapters.
//
// Header-only inline. Uses WIC to bridge from GDI HBITMAP into the WIC
// adapter pipeline, then delegates.

#pragma once

#include <Windows.h>
#include <wincodec.h>

#include <wrl/client.h>

#include <winml/tensors/WinMLTensorCommon.h>
#include <winml/tensors/WinMLTensorWIC.h>

namespace winml
{
namespace tensors
{
namespace gdi
{

inline HRESULT CreateTensorFromHBitmap(
    _In_ IWinMLExecutionTarget*          target,
    _In_ HBITMAP                         bitmap,
    _In_ WICBitmapAlphaChannelOption     alphaOption,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || bitmap == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    HRESULT hr = ::winml::tensors::wic::detail::WinMLTensorsCreateWicFactory(factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmap> wicBitmap;
    hr = factory->CreateBitmapFromHBITMAP(bitmap, nullptr, alphaOption, wicBitmap.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    return ::winml::tensors::wic::CreateTensorFromBitmap(
        target, wicBitmap.Get(), desc, tensor);
}

inline HRESULT CreateTensorFromHIcon(
    _In_ IWinMLExecutionTarget*          target,
    _In_ HICON                           icon,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || icon == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    HRESULT hr = ::winml::tensors::wic::detail::WinMLTensorsCreateWicFactory(factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmap> wicBitmap;
    hr = factory->CreateBitmapFromHICON(icon, wicBitmap.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    return ::winml::tensors::wic::CreateTensorFromBitmap(
        target, wicBitmap.Get(), desc, tensor);
}

} // namespace gdi
} // namespace tensors
} // namespace winml

