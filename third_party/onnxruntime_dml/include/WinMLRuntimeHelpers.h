// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLRuntimeHelpers.h -- C++ convenience helpers for WinML Runtime
//
// Optional header providing smart-pointer typedefs, RAII wrappers, and tensorization helpers
// for WinML Runtime types. Include this header after WinMLRuntime.h.
//
// Tensorization helpers are conditionally compiled based on platform header availability:
//   - WinMLCreateTensorFromWICBitmap   -- requires <wincodec.h> (link windowscodecs.lib)
//   - WinMLCreateTensorFromMFSample    -- requires <mfapi.h>    (link mfplat.lib)
//   - WinMLCreateTensorFromD2DBitmap   -- requires <d2d1.h>     (link d2d1.lib)
//   - WinMLCreateTensorFromPCMAudio    -- always available
//   - WinML::MakeTensorDesc            -- always available

#pragma once

#ifndef WINML_RUNTIME_HELPERS_H
#define WINML_RUNTIME_HELPERS_H

#include <wrl/client.h>
#include <stdexcept>
#include <vector>
#include <cstring>
#include <cmath>
#include <initializer_list>

// Forward declarations -- the MIDL-generated header defines these interfaces.
struct IWinMLRuntime;
struct IWinMLModel;
struct IWinMLPipeline;
struct IWinMLPipelineBuilder;
struct IWinMLTensor;
struct IWinMLExecutionTarget;
struct IWinMLStage;

namespace WinML
{

// ComPtr aliases for WinML interfaces
using RuntimePtr = Microsoft::WRL::ComPtr<IWinMLRuntime>;
using ModelPtr = Microsoft::WRL::ComPtr<IWinMLModel>;
using PipelinePtr = Microsoft::WRL::ComPtr<IWinMLPipeline>;
using PipelineBuilderPtr = Microsoft::WRL::ComPtr<IWinMLPipelineBuilder>;
using TensorPtr = Microsoft::WRL::ComPtr<IWinMLTensor>;
using ExecutionTargetPtr = Microsoft::WRL::ComPtr<IWinMLExecutionTarget>;
using StagePtr = Microsoft::WRL::ComPtr<IWinMLStage>;

// ThrowIfFailed -- throws std::runtime_error on HRESULT failure.
inline void ThrowIfFailed(HRESULT hr)
{
    if (FAILED(hr))
    {
        throw std::runtime_error("WinML Runtime HRESULT failure");
    }
}

// CreateRuntime -- convenience wrapper around WinMLCreateRuntime.
inline HRESULT CreateRuntime(_Out_ RuntimePtr& runtime)
{
    return ::WinMLCreateRuntime(
        IID_IWinMLRuntime, reinterpret_cast<void**>(runtime.ReleaseAndGetAddressOf()));
}

inline HRESULT CreateTensor(_In_ const WINML_TENSOR_DESC* desc,
                            _In_reads_bytes_opt_(dataSize) const void* data,
                            _In_ UINT64 dataSize,
                            _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!desc || !tensor)
    {
        return E_POINTER;
    }

    *tensor = nullptr;

    RuntimePtr runtime;
    HRESULT hr = CreateRuntime(runtime);
    if (FAILED(hr))
    {
        return hr;
    }

    ExecutionTargetPtr target;
    hr = runtime->CreateCpuExecutionTarget(target.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWinMLRawTensorFactory> factory;
    hr = target->QueryInterface(IID_PPV_ARGS(factory.GetAddressOf()));
    if (FAILED(hr))
    {
        return hr;
    }

    return factory->CreateTensor(desc, data, dataSize, tensor);
}

// MakeTensorDesc -- build WINML_TENSOR_DESC from type + initializer_list dims.
//
// Usage:
//   auto desc = WinML::MakeTensorDesc(WINML_TENSOR_DATA_TYPE_FLOAT32, {1, 3, 224, 224});
//
// The returned desc holds a pointer to internal storage. The caller must keep
// the returned object alive (dims vector is stored alongside the desc).
struct TensorDescOwned
{
    WINML_TENSOR_DESC desc;
    std::vector<UINT64> dims;

    TensorDescOwned() = default;

    TensorDescOwned(const TensorDescOwned&) = delete;
    TensorDescOwned& operator=(const TensorDescOwned&) = delete;

    TensorDescOwned(TensorDescOwned&& other) noexcept
        : dims(std::move(other.dims))
        , desc(other.desc)
    {
        desc.dimensions = dims.empty() ? nullptr : dims.data();
        other.desc.dimensions = nullptr;
    }

    TensorDescOwned& operator=(TensorDescOwned&& other) noexcept
    {
        if (this != &other)
        {
            dims = std::move(other.dims);
            desc = other.desc;
            desc.dimensions = dims.empty() ? nullptr : dims.data();
            other.desc.dimensions = nullptr;
        }

        return *this;
    }

    operator const WINML_TENSOR_DESC*() const
    {
        return &desc;
    }

    const WINML_TENSOR_DESC* operator->() const
    {
        return &desc;
    }

    const WINML_TENSOR_DESC& operator*() const
    {
        return desc;
    }
};

inline TensorDescOwned MakeTensorDesc(_In_ WINML_TENSOR_DATA_TYPE dataType,
                                      _In_ std::initializer_list<UINT64> dimensions)
{
    TensorDescOwned owned;
    owned.dims.assign(dimensions.begin(), dimensions.end());
    owned.desc.dataType = dataType;
    owned.desc.dimensionCount = static_cast<UINT32>(owned.dims.size());
    owned.desc.dimensions = owned.dims.data();
    return owned;
}

} // namespace WinML

// Tensorization Helpers -- Conditionally compiled media conversion utilities

// WinMLCreateTensorFromPCMAudio -- Always available
//
// Converts raw PCM audio bytes into a float32 tensor with shape [1, channels, samples].
// Supports 8-bit unsigned, 16-bit signed, 24-bit signed, and 32-bit signed PCM.
// Output values are normalized to [-1.0, 1.0].
inline HRESULT WinMLCreateTensorFromPCMAudio(_In_reads_bytes_(dataSize) const BYTE* pcmData,
                                             _In_ UINT64 dataSize,
                                             _In_ UINT32 sampleRate,
                                             _In_ UINT32 channels,
                                             _In_ UINT32 bitsPerSample,
                                             _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!pcmData || !tensor || channels == 0 || bitsPerSample == 0 || sampleRate == 0)
    {
        return E_INVALIDARG;
    }

    *tensor = nullptr;

    UINT32 bytesPerSample = bitsPerSample / 8;
    UINT32 bytesPerFrame = bytesPerSample * channels;
    if (bytesPerFrame == 0 || dataSize < bytesPerFrame)
    {
        return E_INVALIDARG;
    }

    UINT64 totalFrames = dataSize / bytesPerFrame;
    UINT64 totalSamples = totalFrames * channels;

    // Decode interleaved PCM to normalized float, then deinterleave to [1, C, S]
    std::vector<float> floatData(static_cast<size_t>(totalSamples));

    for (UINT64 frame = 0; frame < totalFrames; ++frame)
    {
        for (UINT32 ch = 0; ch < channels; ++ch)
        {
            const BYTE* samplePtr = pcmData + frame * bytesPerFrame + ch * bytesPerSample;
            float value = 0.0f;

            switch (bitsPerSample)
            {
            case 8:
                // 8-bit PCM is unsigned [0, 255] -> normalize to [-1, 1]
                value = (static_cast<float>(samplePtr[0]) - 128.0f) / 128.0f;
                break;
            case 16:
            {
                INT16 s16 = static_cast<INT16>(samplePtr[0] | (samplePtr[1] << 8));
                value = static_cast<float>(s16) / 32768.0f;
                break;
            }

            case 24:
            {
                INT32 s24 = static_cast<INT32>(samplePtr[0] | (samplePtr[1] << 8) | (samplePtr[2] << 16));
                if (s24 & 0x800000)
                {
                    s24 |= static_cast<INT32>(0xFF000000); // sign-extend
                }

                value = static_cast<float>(s24) / 8388608.0f;
                break;
            }

            case 32:
            {
                INT32 s32;
                memcpy(&s32, samplePtr, sizeof(INT32));
                value = static_cast<float>(s32) / 2147483648.0f;
                break;
            }

            default:
                return E_INVALIDARG;
            }

            // Deinterleave: output layout is [1, channels, totalFrames]
            size_t outIdx = static_cast<size_t>(ch * totalFrames + frame);
            floatData[outIdx] = value;
        }
    }

    // Build tensor desc: [1, channels, totalFrames]
    UINT64 dims[3] = {1, static_cast<UINT64>(channels), totalFrames};
    WINML_TENSOR_DESC desc = {};
    desc.dataType = WINML_TENSOR_DATA_TYPE_FLOAT32;
    desc.dimensionCount = 3;
    desc.dimensions = dims;

    return WinML::CreateTensor(&desc, floatData.data(), static_cast<UINT64>(floatData.size()) * sizeof(float), tensor);
}

// WIC Bitmap Tensorization -- requires <wincodec.h>
#if defined(_WINCODEC_) || __has_include(<wincodec.h>)
#ifndef WINML_HELPERS_HAS_WIC
#define WINML_HELPERS_HAS_WIC

#ifndef _WINCODEC_
#include <wincodec.h>
#endif

// WinMLCreateTensorFromWICBitmap
//
// Loads a WIC bitmap source and produces an NCHW float32 tensor with shape
// [1, 3, targetHeight, targetWidth]. Pixels are normalized to [0, 1] and
// arranged in channel-first (NCHW) layout suitable for vision models.
//
// If targetWidth/targetHeight are 0, the original bitmap dimensions are used.
// The bitmap is converted to 32bppBGRA internally.
inline HRESULT WinMLCreateTensorFromWICBitmap(_In_ IWICBitmapSource* bitmapSource,
                                              _In_ UINT32 targetWidth,
                                              _In_ UINT32 targetHeight,
                                              _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!bitmapSource || !tensor)
    {
        return E_INVALIDARG;
    }

    *tensor = nullptr;

    HRESULT hr;

    // Get original dimensions if targets are 0
    UINT srcWidth = 0, srcHeight = 0;
    hr = bitmapSource->GetSize(&srcWidth, &srcHeight);
    if (FAILED(hr))
    {
        return hr;
    }

    if (targetWidth == 0)
    {
        targetWidth = srcWidth;
    }

    if (targetHeight == 0)
    {
        targetHeight = srcHeight;
    }

    // Scale if dimensions differ
    Microsoft::WRL::ComPtr<IWICBitmapSource> scaledSource;
    if (srcWidth != targetWidth || srcHeight != targetHeight)
    {
        Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
        hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
        if (FAILED(hr))
        {
            return hr;
        }

        Microsoft::WRL::ComPtr<IWICBitmapScaler> scaler;
        hr = factory->CreateBitmapScaler(&scaler);
        if (FAILED(hr))
        {
            return hr;
        }

        hr = scaler->Initialize(bitmapSource, targetWidth, targetHeight, WICBitmapInterpolationModeHighQualityCubic);
        if (FAILED(hr))
        {
            return hr;
        }

        scaledSource = scaler;
    }
    else
    {
        scaledSource = bitmapSource;
    }

    // Convert to 32bppBGRA
    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICFormatConverter> converter;
    hr = factory->CreateFormatConverter(&converter);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = converter->Initialize(scaledSource.Get(),
                               GUID_WICPixelFormat32bppBGRA,
                               WICBitmapDitherTypeNone,
                               nullptr,
                               0.0,
                               WICBitmapPaletteTypeCustom);
    if (FAILED(hr))
    {
        return hr;
    }

    // Copy pixels to BGRA buffer
    UINT stride = targetWidth * 4;
    UINT64 bufferSize = static_cast<UINT64>(stride) * targetHeight;
    std::vector<BYTE> bgra(static_cast<size_t>(bufferSize));
    hr = converter->CopyPixels(nullptr, stride, static_cast<UINT>(bufferSize), bgra.data());
    if (FAILED(hr))
    {
        return hr;
    }

    // Convert BGRA HWC -> float NCHW [1, 3, H, W], normalized to [0, 1]
    UINT64 pixelCount = static_cast<UINT64>(targetWidth) * targetHeight;
    std::vector<float> nchw(static_cast<size_t>(3 * pixelCount));

    for (UINT32 y = 0; y < targetHeight; ++y)
    {
        for (UINT32 x = 0; x < targetWidth; ++x)
        {
            size_t srcIdx = (static_cast<size_t>(y) * targetWidth + x) * 4;
            size_t pixIdx = static_cast<size_t>(y) * targetWidth + x;

            float b = static_cast<float>(bgra[srcIdx + 0]) / 255.0f;
            float g = static_cast<float>(bgra[srcIdx + 1]) / 255.0f;
            float r = static_cast<float>(bgra[srcIdx + 2]) / 255.0f;

            // NCHW: channel 0=R, 1=G, 2=B
            nchw[0 * pixelCount + pixIdx] = r;
            nchw[1 * pixelCount + pixIdx] = g;
            nchw[2 * pixelCount + pixIdx] = b;
        }
    }

    // Build tensor: [1, 3, targetHeight, targetWidth]
    UINT64 dims[4] = {1, 3, targetHeight, targetWidth};
    WINML_TENSOR_DESC desc = {};
    desc.dataType = WINML_TENSOR_DATA_TYPE_FLOAT32;
    desc.dimensionCount = 4;
    desc.dimensions = dims;

    return WinML::CreateTensor(&desc, nchw.data(), static_cast<UINT64>(nchw.size()) * sizeof(float), tensor);
}

// WinMLCreateTensorFromWICFile -- convenience to load an image file directly.
//
// Opens the file via WIC, decodes the first frame, and calls
// WinMLCreateTensorFromWICBitmap.
inline HRESULT WinMLCreateTensorFromWICFile(_In_z_ PCWSTR filePath,
                                            _In_ UINT32 targetWidth,
                                            _In_ UINT32 targetHeight,
                                            _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!filePath || !tensor)
    {
        return E_INVALIDARG;
    }

    *tensor = nullptr;

    HRESULT hr;
    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
    hr = factory->CreateDecoderFromFilename(filePath, nullptr, GENERIC_READ, WICDecodeMetadataCacheOnLoad, &decoder);
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
    hr = decoder->GetFrame(0, &frame);
    if (FAILED(hr))
    {
        return hr;
    }

    return WinMLCreateTensorFromWICBitmap(frame.Get(), targetWidth, targetHeight, tensor);
}

#endif // WINML_HELPERS_HAS_WIC
#endif // _WINCODEC_ || __has_include(<wincodec.h>)

// Media Foundation Sample Tensorization -- requires <mfapi.h>
#if defined(_MFAPI_H_) || __has_include(<mfapi.h>)
#ifndef WINML_HELPERS_HAS_MF
#define WINML_HELPERS_HAS_MF

#ifndef _MFAPI_H_
#include <mfapi.h>
#include <mfidl.h>
#endif

// WinMLCreateTensorFromMFSample
//
// Extracts the first buffer from an IMFSample, reads the raw frame data,
// and produces an NCHW float32 tensor with shape [1, 3, height, width].
// The caller must specify the frame dimensions and the pixel stride (bytes
// per row). Assumes NV12 or BGRA input -- only BGRA path is fully normalized.
inline HRESULT WinMLCreateTensorFromMFSample(_In_ IMFSample* sample,
                                             _In_ UINT32 width,
                                             _In_ UINT32 height,
                                             _In_ UINT32 stride,
                                             _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!sample || !tensor || width == 0 || height == 0)
    {
        return E_INVALIDARG;
    }

    *tensor = nullptr;

    HRESULT hr;
    Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
    hr = sample->GetBufferByIndex(0, &buffer);
    if (FAILED(hr))
    {
        return hr;
    }

    BYTE* rawData = nullptr;
    DWORD maxLen = 0, curLen = 0;
    hr = buffer->Lock(&rawData, &maxLen, &curLen);
    if (FAILED(hr))
    {
        return hr;
    }

    if (stride == 0)
    {
        stride = width * 4; // assume BGRA
    }

    UINT64 pixelCount = static_cast<UINT64>(width) * height;
    std::vector<float> nchw(static_cast<size_t>(3 * pixelCount));

    // Interpret as BGRA, convert to NCHW float [0, 1]
    for (UINT32 y = 0; y < height; ++y)
    {
        const BYTE* row = rawData + static_cast<size_t>(y) * stride;
        for (UINT32 x = 0; x < width; ++x)
        {
            size_t srcIdx = static_cast<size_t>(x) * 4;
            size_t pixIdx = static_cast<size_t>(y) * width + x;

            float b = static_cast<float>(row[srcIdx + 0]) / 255.0f;
            float g = static_cast<float>(row[srcIdx + 1]) / 255.0f;
            float r = static_cast<float>(row[srcIdx + 2]) / 255.0f;

            nchw[0 * pixelCount + pixIdx] = r;
            nchw[1 * pixelCount + pixIdx] = g;
            nchw[2 * pixelCount + pixIdx] = b;
        }
    }

    buffer->Unlock();

    UINT64 dims[4] = {1, 3, height, width};
    WINML_TENSOR_DESC desc = {};
    desc.dataType = WINML_TENSOR_DATA_TYPE_FLOAT32;
    desc.dimensionCount = 4;
    desc.dimensions = dims;

    return WinML::CreateTensor(&desc, nchw.data(), static_cast<UINT64>(nchw.size()) * sizeof(float), tensor);
}

#endif // WINML_HELPERS_HAS_MF
#endif // _MFAPI_H_ || __has_include(<mfapi.h>)

// D2D Bitmap Tensorization -- requires <d2d1.h>
#if defined(_D2D1_H_) || __has_include(<d2d1.h>)
#ifndef WINML_HELPERS_HAS_D2D
#define WINML_HELPERS_HAS_D2D

#ifndef _D2D1_H_
#include <d2d1.h>
#endif
#include <d2d1_1.h>

// WinMLCreateTensorFromD2DBitmap
//
// Maps an ID2D1Bitmap1 (must have D2D1_BITMAP_OPTIONS_CPU_READ) to CPU memory,
// reads the BGRA pixels, and produces an NCHW float32 tensor [1, 3, H, W].
// The bitmap must support Map/Unmap (staging bitmap).
inline HRESULT WinMLCreateTensorFromD2DBitmap(_In_ ID2D1Bitmap1* bitmap, _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!bitmap || !tensor)
    {
        return E_INVALIDARG;
    }

    *tensor = nullptr;

    D2D1_SIZE_U size = bitmap->GetPixelSize();
    UINT32 width = size.width;
    UINT32 height = size.height;
    if (width == 0 || height == 0)
    {
        return E_INVALIDARG;
    }

    D2D1_MAPPED_RECT mapped = {};
    HRESULT hr = bitmap->Map(D2D1_MAP_OPTIONS_READ, &mapped);
    if (FAILED(hr))
    {
        return hr;
    }

    UINT64 pixelCount = static_cast<UINT64>(width) * height;
    std::vector<float> nchw(static_cast<size_t>(3 * pixelCount));

    for (UINT32 y = 0; y < height; ++y)
    {
        const BYTE* row = mapped.bits + static_cast<size_t>(y) * mapped.pitch;
        for (UINT32 x = 0; x < width; ++x)
        {
            size_t srcIdx = static_cast<size_t>(x) * 4;
            size_t pixIdx = static_cast<size_t>(y) * width + x;

            float b = static_cast<float>(row[srcIdx + 0]) / 255.0f;
            float g = static_cast<float>(row[srcIdx + 1]) / 255.0f;
            float r = static_cast<float>(row[srcIdx + 2]) / 255.0f;

            nchw[0 * pixelCount + pixIdx] = r;
            nchw[1 * pixelCount + pixIdx] = g;
            nchw[2 * pixelCount + pixIdx] = b;
        }
    }

    bitmap->Unmap();

    UINT64 dims[4] = {1, 3, height, width};
    WINML_TENSOR_DESC desc = {};
    desc.dataType = WINML_TENSOR_DATA_TYPE_FLOAT32;
    desc.dimensionCount = 4;
    desc.dimensions = dims;

    return WinML::CreateTensor(&desc, nchw.data(), static_cast<UINT64>(nchw.size()) * sizeof(float), tensor);
}

#endif // WINML_HELPERS_HAS_D2D
#endif // _D2D1_H_ || __has_include(<d2d1.h>)

// D3D12 Resource Extraction Helper -- requires <d3d12.h>
#if defined(__d3d12_h__) || __has_include(<d3d12.h>)
#ifndef WINML_HELPERS_HAS_D3D12
#define WINML_HELPERS_HAS_D3D12

#ifndef __d3d12_h__
#include <d3d12.h>
#endif

// WinMLTensorGetD3D12Resource
//
// Extracts the ID3D12Resource from a GPU-backed tensor. Queries the tensor's
// IWinMLD3D12Tensor capability for its buffer binding and QIs the resource for
// ID3D12Resource.
inline HRESULT WinMLTensorGetD3D12Resource(_In_ IWinMLTensor* tensor, _COM_Outptr_ ID3D12Resource** d3d12Resource)
{
    if (!tensor || !d3d12Resource)
    {
        return E_INVALIDARG;
    }

    *d3d12Resource = nullptr;

    IWinMLD3D12Tensor* d3d12Tensor = nullptr;
    HRESULT hr = tensor->QueryInterface(__uuidof(IWinMLD3D12Tensor), reinterpret_cast<void**>(&d3d12Tensor));
    if (FAILED(hr))
    {
        return hr;
    }

    WINML_BUFFER_BINDING binding = {};
    hr = d3d12Tensor->GetBufferBinding(&binding);
    d3d12Tensor->Release();
    if (FAILED(hr))
    {
        return hr;
    }

    if (!binding.resource)
    {
        return E_FAIL;
    }

    hr = binding.resource->QueryInterface(__uuidof(ID3D12Resource), reinterpret_cast<void**>(d3d12Resource));

    // GetBufferBinding AddRefs the resource for the caller -- release our ref.
    binding.resource->Release();

    return hr;
}

#endif // WINML_HELPERS_HAS_D3D12
#endif // __d3d12_h__ || __has_include(<d3d12.h>)

#endif // WINML_RUNTIME_HELPERS_H
