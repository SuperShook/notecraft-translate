// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensorRaw.h - Raw-buffer image and audio adapters.
//
// Header-only inline. Useful for unit tests, custom decoders, and any
// pipeline that has already decoded into a BYTE* buffer.
//
// The image adapters (CreateTensorFromRawImage / WriteTensorFromRawImage /
// WriteTensorToRawImage) are thin marshalling wrappers: all resize /
// channel-reorder / normalize / NCHW-transpose numerics (forward and
// reverse) live in the runtime DLL behind
// the target-owned domain factories, so this public header carries no conversion logic and
// stays serviceable through a DLL update. The same DLL chokepoint also backs
// the WIC / GDI adapters, which funnel their decoded pixels
// through here. The audio adapters remain pure inline CPU.

#pragma once

#include <Windows.h>
#include <dxgiformat.h>
#include <mmreg.h>
#include <wrl/client.h>

#include <winml/tensors/WinMLTensorCommon.h>

namespace winml
{
namespace tensors
{
namespace raw
{

// Image: BYTE* + DXGI_FORMAT -> IWinMLTensor (NCHW float32 RGB by default).
//
// Supported formats:
//   DXGI_FORMAT_R8G8B8A8_UNORM, DXGI_FORMAT_B8G8R8A8_UNORM,
//   DXGI_FORMAT_R8G8B8A8_UNORM_SRGB, DXGI_FORMAT_B8G8R8A8_UNORM_SRGB,
//   DXGI_FORMAT_R8_UNORM (single-channel grayscale).
// Any other format returns DXGI_ERROR_UNSUPPORTED.
inline HRESULT CreateTensorFromRawImage(
    _In_ IWinMLExecutionTarget*          target,
    _In_reads_bytes_(byteSize) const BYTE* pixels,
    _In_ UINT64                          byteSize,
    _In_ UINT32                          width,
    _In_ UINT32                          height,
    _In_ UINT32                          strideInBytes,
    _In_ DXGI_FORMAT                     format,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || pixels == nullptr)
    {
        return E_POINTER;
    }

    // All resize / channel-reorder / normalize / NCHW-transpose numerics
    // live in the runtime DLL behind
    // IWinMLImageTensorFactory::CreateTensorFromImageMemory. This wrapper only
    // marshals arguments so the public header carries no conversion logic
    // and stays serviceable through a DLL update.
    Microsoft::WRL::ComPtr<IWinMLImageTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->CreateTensorFromImageMemory(
        pixels, byteSize, width, height, strideInBytes,
        static_cast<UINT32>(format), desc, tensor);
}

// CreateTensorFromRawTensorBuffer - wrap a caller-owned CPU buffer that is
// already laid out in the exact tensor shape (desc->dataType + dims).
// byteCount must equal the shape-required byte size exactly.
//
// accessMode COPY (default) takes a private copy; the caller's buffer may be
// freed or reused immediately. accessMode READ constructs a non-owning,
// read-only CPU view that aliases `data` with no copy (zero-copy ingest);
// accessMode READWRITE constructs a read-write view whose WRITE locks and
// in-place ops mutate the caller's buffer directly. The caller MUST keep
// `data` valid for the
// tensor's lifetime. The optional `lifetimeKeepAlive` COM object is AddRef'd to
// anchor the backing storage (e.g. an IMFMediaBuffer); pass nullptr when the
// caller guarantees the buffer lifetime by other means, or an object whose
// final Release frees the buffer to transfer ownership (move/adopt). A READ
// tensor rejects WRITE locks and in-place tensor-ops. This wrapper only marshals
// arguments; the construction primitive lives in the runtime DLL behind
// IWinMLRawTensorFactory.
inline HRESULT CreateTensorFromRawTensorBuffer(
    _In_ IWinMLExecutionTarget*          target,
    _In_ const WINML_TENSOR_DESC*        desc,
    _In_reads_bytes_(byteCount) BYTE*    data,
    _In_ UINT64                          byteCount,
    _In_ WINML_TENSOR_ACCESS_MODE        accessMode,
    _In_opt_ IUnknown*                   lifetimeKeepAlive,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || desc == nullptr || data == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLRawTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->CreateTensorFromRawBuffer(
        desc, data, byteCount, accessMode, lifetimeKeepAlive, tensor);
}

// const-buffer overload: accepts a read-only source for COPY (private copy) or
// READ (non-owning read-only view), so callers with a `const BYTE*` need no
// const_cast for the common read paths. READWRITE is rejected with E_INVALIDARG
// because a read-write view must be able to mutate the caller's buffer, which a
// const pointer cannot promise -- use the BYTE* overload for produce-into-caller
// scenarios. The const_cast is sound here: COPY only reads `data` (it copies),
// and a READ tensor's write-gate rejects every WRITE lock and in-place op.
inline HRESULT CreateTensorFromRawTensorBuffer(
    _In_ IWinMLExecutionTarget*              target,
    _In_ const WINML_TENSOR_DESC*            desc,
    _In_reads_bytes_(byteCount) const BYTE*  data,
    _In_ UINT64                              byteCount,
    _In_ WINML_TENSOR_ACCESS_MODE           accessMode,
    _In_opt_ IUnknown*                       lifetimeKeepAlive,
    _COM_Outptr_ IWinMLTensor**             tensor) noexcept
{
    if (tensor != nullptr)
    {
        *tensor = nullptr;
    }
    if (accessMode == WINML_TENSOR_ACCESS_MODE_READWRITE)
    {
        return E_INVALIDARG;
    }
    return CreateTensorFromRawTensorBuffer(
        target, desc, const_cast<BYTE*>(data), byteCount, accessMode, lifetimeKeepAlive, tensor);
}

// WriteTensorFromRawImage - hot-loop variant of CreateTensorFromRawImage
// that writes into a caller-allocated destination tensor instead of
// allocating one per call. Same DLL-backed conversion; this wrapper only
// marshals arguments.
inline HRESULT WriteTensorFromRawImage(
    _In_ IWinMLExecutionTarget*          target,
    _In_reads_bytes_(byteSize) const BYTE* pixels,
    _In_ UINT64                          byteSize,
    _In_ UINT32                          width,
    _In_ UINT32                          height,
    _In_ UINT32                          strideInBytes,
    _In_ DXGI_FORMAT                     format,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _Inout_ IWinMLTensor*                destination) noexcept
{
    if (destination == nullptr)
    {
        return E_POINTER;
    }
    if (target == nullptr || pixels == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLImageTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->WriteTensorFromImageMemory(
        pixels, byteSize, width, height, strideInBytes,
        static_cast<UINT32>(format), desc, destination);
}

// WriteTensorToRawImage - reverse direction: pack a tensor's denormalized,
// dequantized, channel-reordered pixels into the caller's `pixels` buffer.
// The conversion numerics live in the runtime DLL behind
// IWinMLImageTensorFactory::WriteImageMemoryFromTensor; this wrapper only marshals
// arguments so the public header carries no reverse-path logic.
inline HRESULT WriteTensorToRawImage(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTensor*                   tensor,
    _In_ UINT32                          width,
    _In_ UINT32                          height,
    _In_ UINT32                          strideInBytes,
    _In_ DXGI_FORMAT                     format,
    _In_opt_ const WINML_IMAGE_TENSOR_DESC* desc,
    _Out_writes_bytes_(byteSize) BYTE*   pixels,
    _In_ UINT64                          byteSize) noexcept
{
    if (pixels == nullptr || tensor == nullptr)
    {
        return E_POINTER;
    }
    if (target == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLImageTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->WriteImageMemoryFromTensor(
        tensor, width, height, strideInBytes,
        static_cast<UINT32>(format), desc, pixels, byteSize);
}

// Audio: BYTE* + WAVEFORMATEX -> IWinMLTensor (mono float32 by default).
// Performs interleaved-PCM unpacking, channel down-mixing, and dtype
// conversion. No resampling in the raw helper - callers requiring sample
// rate conversion should resample before calling, or use the Media
// Foundation adapter.

namespace detail
{

inline HRESULT WinMLTensorsDecodeOneSample(
    const BYTE*    src,
    WORD           bitsPerSample,
    BOOL           isFloat,
    float*         out) noexcept
{
    if (src == nullptr || out == nullptr)
    {
        return E_POINTER;
    }
    if (isFloat)
    {
        if (bitsPerSample == 32)
        {
            float v;
            memcpy(&v, src, sizeof(v));
            *out = v;
            return S_OK;
        }
        if (bitsPerSample == 64)
        {
            double v;
            memcpy(&v, src, sizeof(v));
            *out = static_cast<float>(v);
            return S_OK;
        }
        return E_INVALIDARG;
    }

    switch (bitsPerSample)
    {
        case 8:
        {
            // Win32 PCM 8-bit is unsigned [0, 255], centered on 128.
            const int v = static_cast<int>(src[0]) - 128;
            *out = static_cast<float>(v) / 128.0f;
            return S_OK;
        }
        case 16:
        {
            INT16 v; memcpy(&v, src, sizeof(v));
            *out = static_cast<float>(v) / 32768.0f;
            return S_OK;
        }
        case 24:
        {
            // 3-byte little-endian signed.
            INT32 v = static_cast<INT32>(src[0])
                    | (static_cast<INT32>(src[1]) << 8)
                    | (static_cast<INT32>(src[2]) << 16);
            if (v & 0x00800000) v |= 0xFF000000; // sign-extend.
            *out = static_cast<float>(v) / static_cast<float>(1 << 23);
            return S_OK;
        }
        case 32:
        {
            INT32 v; memcpy(&v, src, sizeof(v));
            *out = static_cast<float>(v) / 2147483648.0f;
            return S_OK;
        }
        default:
            return E_INVALIDARG;
    }
}

// Normalizes a WAVEFORMATEX / WAVEFORMATEXTENSIBLE into the byte blob the
// serviceable IWinMLAudioTensorFactory methods consume. Base PCM / IEEE float
// ignore cbSize (officially undefined for WAVE_FORMAT_PCM and frequently
// uninitialized), forwarding a clean sizeof(WAVEFORMATEX); only
// WAVE_FORMAT_EXTENSIBLE forwards the full WAVEFORMATEXTENSIBLE.
inline HRESULT WinMLTensorsNormalizeWaveBlob(
    const WAVEFORMATEX*    format,
    WAVEFORMATEXTENSIBLE*  blob,
    UINT32*                blobSize) noexcept
{
    if (format == nullptr || blob == nullptr || blobSize == nullptr)
    {
        return E_POINTER;
    }
    ZeroMemory(blob, sizeof(*blob));
    if (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE)
    {
        if (format->cbSize < sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX))
        {
            return E_INVALIDARG;
        }
        *blob = *reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(format);
        *blobSize = sizeof(WAVEFORMATEXTENSIBLE);
        return S_OK;
    }
    blob->Format = *format;
    blob->Format.cbSize = 0;
    *blobSize = sizeof(WAVEFORMATEX);
    return S_OK;
}

} // namespace detail

// CreateTensorFromPcm - decode interleaved PCM into a tensor. All decode /
// downmix / sliding-window framing / dtype-conversion numerics live in the
// runtime DLL behind IWinMLAudioTensorFactory::CreateTensorFromPcm; this wrapper
// only normalizes the WAVEFORMATEX into a byte blob and marshals arguments so
// the public header carries no conversion logic and stays serviceable through a
// DLL update. No resampling - callers requiring sample-rate conversion should
// resample before calling, or use the Media Foundation adapter.
inline HRESULT CreateTensorFromPcm(
    _In_ IWinMLExecutionTarget*          target,
    _In_reads_bytes_(byteSize) const BYTE* samples,
    _In_ UINT64                          byteSize,
    _In_ const WAVEFORMATEX*             format,
    _In_opt_ const WINML_AUDIO_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || samples == nullptr || format == nullptr)
    {
        return E_POINTER;
    }

    WAVEFORMATEXTENSIBLE blob{};
    UINT32               blobSize = 0;
    HRESULT hr = detail::WinMLTensorsNormalizeWaveBlob(format, &blob, &blobSize);
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWinMLAudioTensorFactory> factory;
    hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->CreateTensorFromPcm(
        samples, byteSize, reinterpret_cast<const BYTE*>(&blob), blobSize, desc, tensor);
}

// WriteTensorToPcm - reverse direction: dequantize an audio tensor and pack
// interleaved PCM samples into the caller's buffer. All numerics live in the
// runtime DLL behind IWinMLAudioTensorFactory::WriteTensorToPcm; this wrapper only
// normalizes the WAVEFORMATEX and marshals arguments.
inline HRESULT WriteTensorToPcm(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTensor*                   tensor,
    _In_ const WAVEFORMATEX*             format,
    _Out_writes_bytes_(byteSize) BYTE*   samples,
    _In_ UINT64                          byteSize) noexcept
{
    if (samples == nullptr || tensor == nullptr || format == nullptr)
    {
        return E_POINTER;
    }
    if (target == nullptr)
    {
        return E_POINTER;
    }

    WAVEFORMATEXTENSIBLE blob{};
    UINT32               blobSize = 0;
    HRESULT hr = detail::WinMLTensorsNormalizeWaveBlob(format, &blob, &blobSize);
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IWinMLAudioTensorFactory> factory;
    hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->WriteTensorToPcm(
        tensor, reinterpret_cast<const BYTE*>(&blob), blobSize, samples, byteSize);
}

} // namespace raw
} // namespace tensors
} // namespace winml
