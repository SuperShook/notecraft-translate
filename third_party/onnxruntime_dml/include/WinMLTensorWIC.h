// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensorWIC.h - WIC (Windows Imaging Component) adapters.
//
// Header-only inline. Uses the raw-buffer adapter from <winml/tensors/WinMLTensorRaw.h>
// for the actual pixel-to-tensor conversion; this header is responsible only
// for WIC decoding, format conversion, and encoding.
//
// Link against windowscodecs.lib. Apartment: any. Creates a fresh WIC factory
// per call via WinMLTensorsCreateWicFactory.

#pragma once

#include <Windows.h>
#include <wincodec.h>
#include <intsafe.h>
#include <wrl/client.h>
#include <memory>

#include <winml/tensors/WinMLTensorCommon.h>
#include <winml/tensors/WinMLTensorRaw.h>

namespace winml
{
namespace tensors
{
namespace wic
{

namespace detail
{

inline HRESULT WinMLTensorsCreateWicFactory(IWICImagingFactory** outFactory) noexcept
{
    if (outFactory == nullptr)
    {
        return E_POINTER;
    }
    *outFactory = nullptr;
    return CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                            CLSCTX_INPROC_SERVER, IID_PPV_ARGS(outFactory));
}

inline HRESULT WinMLTensorsConvertToBgra(
    IWICImagingFactory* factory,
    IWICBitmapSource*   source,
    IWICBitmapSource**  converted) noexcept
{
    if (factory == nullptr || source == nullptr || converted == nullptr)
    {
        return E_POINTER;
    }
    *converted = nullptr;

    WICPixelFormatGUID srcFormat{};
    HRESULT hr = source->GetPixelFormat(&srcFormat);
    if (FAILED(hr))
    {
        return hr;
    }

    if (srcFormat == GUID_WICPixelFormat32bppBGRA)
    {
        source->AddRef();
        *converted = source;
        return S_OK;
    }

    Microsoft::WRL::ComPtr<IWICFormatConverter> fc;
    hr = factory->CreateFormatConverter(fc.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    hr = fc->Initialize(source, GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone,
                        nullptr, 0.0, WICBitmapPaletteTypeMedianCut);
    if (FAILED(hr))
    {
        return hr;
    }

    *converted = fc.Detach();
    return S_OK;
}

} // namespace detail

// Forward: IWICBitmapSource -> IWinMLTensor (NCHW float32 RGB by default).
inline HRESULT CreateTensorFromBitmap(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWICBitmapSource*               source,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || source == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    HRESULT hr = detail::WinMLTensorsCreateWicFactory(factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapSource> bgra;
    hr = detail::WinMLTensorsConvertToBgra(factory.Get(), source, bgra.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    UINT srcWidth = 0, srcHeight = 0;
    hr = bgra->GetSize(&srcWidth, &srcHeight);
    if (FAILED(hr))
    {
        return hr;
    }

    // srcWidth/srcHeight come from a decoded image whose header is
    // attacker-controlled; compute the stride and buffer size with checked
    // arithmetic so a malicious image cannot overflow the UINT32 math and
    // under-allocate the CopyPixels destination.
    UINT32 stride = 0;
    if (FAILED(UInt32Mult(srcWidth, 4u, &stride)))
    {
        return HRESULT_FROM_WIN32(ERROR_ARITHMETIC_OVERFLOW);
    }
    UINT32 bufferSize = 0;
    if (FAILED(UInt32Mult(stride, srcHeight, &bufferSize)))
    {
        return HRESULT_FROM_WIN32(ERROR_ARITHMETIC_OVERFLOW);
    }
    std::unique_ptr<BYTE[]> pixels(new (std::nothrow) BYTE[bufferSize]);
    if (pixels == nullptr)
    {
        return E_OUTOFMEMORY;
    }

    hr = bgra->CopyPixels(nullptr, stride, bufferSize, pixels.get());
    if (SUCCEEDED(hr))
    {
        hr = ::winml::tensors::raw::CreateTensorFromRawImage(
            target, pixels.get(), static_cast<UINT64>(bufferSize),
            srcWidth, srcHeight, stride,
            DXGI_FORMAT_B8G8R8A8_UNORM, desc, tensor);
    }
    return hr;
}

inline HRESULT CreateTensorFromBitmapFile(
    _In_ IWinMLExecutionTarget*          target,
    _In_z_ PCWSTR                        path,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || path == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    HRESULT hr = detail::WinMLTensorsCreateWicFactory(factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
    hr = factory->CreateDecoderFromFilename(path, nullptr, GENERIC_READ,
                                            WICDecodeMetadataCacheOnDemand, decoder.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
    hr = decoder->GetFrame(0, frame.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    return CreateTensorFromBitmap(target, frame.Get(), desc, tensor);
}

// Reverse: IWinMLTensor -> IWICBitmap (BGRA8).
inline HRESULT CreateBitmapFromTensor(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTensor*                   tensor,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _COM_Outptr_ IWICBitmap**            bitmap) noexcept
{
    if (bitmap == nullptr)
    {
        return E_POINTER;
    }
    *bitmap = nullptr;
    if (target == nullptr || tensor == nullptr)
    {
        return E_POINTER;
    }

    WINML_TENSOR_DESC tensorDesc{};
    HRESULT hr = tensor->GetDesc(&tensorDesc);
    if (FAILED(hr))
    {
        return hr;
    }
    if (tensorDesc.dimensionCount != 4)
    {
        return E_INVALIDARG;
    }
    if (tensorDesc.dimensions[3] > static_cast<UINT64>(INT_MAX) ||
        tensorDesc.dimensions[2] > static_cast<UINT64>(INT_MAX))
    {
        return E_INVALIDARG;
    }

    const UINT32 width  = static_cast<UINT32>(tensorDesc.dimensions[3]);
    const UINT32 height = static_cast<UINT32>(tensorDesc.dimensions[2]);
    if (width == 0 || height == 0)
    {
        return E_INVALIDARG;
    }

    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    hr = detail::WinMLTensorsCreateWicFactory(factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmap> created;
    hr = factory->CreateBitmap(width, height, GUID_WICPixelFormat32bppBGRA,
                               WICBitmapCacheOnLoad, created.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapLock> lock;
    WICRect rect = { 0, 0, static_cast<INT>(width), static_cast<INT>(height) };
    hr = created->Lock(&rect, WICBitmapLockWrite, lock.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    UINT bufferSize = 0, stride = 0;
    BYTE* dstBytes = nullptr;
    hr = lock->GetStride(&stride);
    if (SUCCEEDED(hr))
    {
        hr = lock->GetDataPointer(&bufferSize, &dstBytes);
    }
    if (SUCCEEDED(hr))
    {
        hr = ::winml::tensors::raw::WriteTensorToRawImage(
            target, tensor, width, height, stride,
            DXGI_FORMAT_B8G8R8A8_UNORM, desc, dstBytes, bufferSize);
    }
    lock.Reset();
    if (FAILED(hr))
    {
        return hr;
    }

    *bitmap = created.Detach();
    return S_OK;
}

inline HRESULT EncodeTensorToFile(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTensor*                   tensor,
    _In_z_ PCWSTR                        path,
    _In_ REFGUID                         containerFormat,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc) noexcept
{
    if (target == nullptr || tensor == nullptr || path == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWICBitmap> bmp;
    HRESULT hr = CreateBitmapFromTensor(target, tensor, desc, bmp.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    hr = detail::WinMLTensorsCreateWicFactory(factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICStream> stream;
    hr = factory->CreateStream(stream.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    hr = stream->InitializeFromFilename(path, GENERIC_WRITE);
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapEncoder> encoder;
    hr = factory->CreateEncoder(containerFormat, nullptr, encoder.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    hr = encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache);
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapFrameEncode> frame;
    hr = encoder->CreateNewFrame(frame.GetAddressOf(), nullptr);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = frame->Initialize(nullptr);
    if (FAILED(hr))
    {
        return hr;
    }

    UINT w = 0, h = 0;
    hr = bmp->GetSize(&w, &h);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = frame->SetSize(w, h);
    if (FAILED(hr))
    {
        return hr;
    }

    WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
    hr = frame->SetPixelFormat(&format);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = frame->WriteSource(bmp.Get(), nullptr);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = frame->Commit();
    if (FAILED(hr))
    {
        return hr;
    }

    return encoder->Commit();
}

} // namespace wic
} // namespace tensors
} // namespace winml

