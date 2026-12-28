// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensorCommon.h - Shared types for WinML tensorization adapters.
//
// This header defines the shared option / metadata structs and enums used
// by every per-vertical adapter header in this directory. It pulls in only
// the core WinML runtime headers plus <Windows.h> and is safe to include
// in pure native C/C++ translation units.
//
// The pure-data value types that cross the tensor-factory boundaries
// live in WinMLTensorFactory.idl and the MIDL-generated WinMLTensorFactory.h:
// namely WINML_TENSOR_LAYOUT_FORMAT, WINML_TENSOR_CHANNEL_ORDER,
// WINML_TENSOR_QUANTIZATION_MODE, WINML_TENSOR_QUANTIZATION,
// WINML_TENSOR_ACCESS_MODE, WINML_TENSOR_NORMALIZATION,
// WINML_TENSOR_LAYOUT, WINML_VIDEO_FRAME_METADATA.
// This header re-exports them as aliases inside winml::tensors so
// `winml::tensors::WINML_TENSOR_LAYOUT` spellings compile, and layers
// inline C++ helper functions on top.
//
// See docs/runtime/tensorization.md for the
// consumer-facing contract.

#pragma once

#include <Windows.h>
#include <climits>
#include <memory>
#include <new>

#include <wrl/client.h>

#include <WinMLRuntime.h>
#include <WinMLTensor.h>
#include <WinMLTensorFactory.h>

namespace winml
{
namespace tensors
{

// Aliases for the MIDL-defined value types. Enum values themselves live
// in the global namespace per C convention; reference them unqualified
// or as `::WINML_TENSOR_LAYOUT_FORMAT_NCHW`.
using WINML_TENSOR_LAYOUT_FORMAT  = ::WINML_TENSOR_LAYOUT_FORMAT;
using WINML_TENSOR_CHANNEL_ORDER  = ::WINML_TENSOR_CHANNEL_ORDER;
using WINML_TENSOR_QUANTIZATION_MODE     = ::WINML_TENSOR_QUANTIZATION_MODE;
using WINML_TENSOR_QUANTIZATION   = ::WINML_TENSOR_QUANTIZATION;
using WINML_TENSOR_ACCESS_MODE    = ::WINML_TENSOR_ACCESS_MODE;
using WINML_TENSOR_NORMALIZATION  = ::WINML_TENSOR_NORMALIZATION;
using WINML_IMAGE_TENSOR_DESC     = ::WINML_IMAGE_TENSOR_DESC;
using WINML_AUDIO_TENSOR_DESC     = ::WINML_AUDIO_TENSOR_DESC;
using WINML_TOKEN_TENSOR_DESC     = ::WINML_TOKEN_TENSOR_DESC;
using WINML_VIDEO_FRAME_METADATA  = ::WINML_VIDEO_FRAME_METADATA;

inline WINML_TENSOR_NORMALIZATION WinMLTensorsImageNetNormalization() noexcept
{
    WINML_TENSOR_NORMALIZATION p{};
    p.mean[0]  = 123.675f;  p.mean[1]  = 116.28f;  p.mean[2]  = 103.53f;  p.mean[3]  = 0.0f;
    p.scale[0] = 1.0f / (0.229f * 255.0f);
    p.scale[1] = 1.0f / (0.224f * 255.0f);
    p.scale[2] = 1.0f / (0.225f * 255.0f);
    p.scale[3] = 1.0f;
    return p;
}

inline WINML_TENSOR_NORMALIZATION WinMLTensorsUnitNormalization() noexcept
{
    WINML_TENSOR_NORMALIZATION p{};
    p.mean[0]  = 0.0f;       p.mean[1]  = 0.0f;       p.mean[2]  = 0.0f;       p.mean[3]  = 0.0f;
    p.scale[0] = 1.0f / 255.0f;
    p.scale[1] = 1.0f / 255.0f;
    p.scale[2] = 1.0f / 255.0f;
    p.scale[3] = 1.0f / 255.0f;
    return p;
}

inline WINML_TENSOR_NORMALIZATION WinMLTensorsIdentityNormalization() noexcept
{
    WINML_TENSOR_NORMALIZATION p{};
    p.mean[0]  = 0.0f; p.mean[1]  = 0.0f; p.mean[2]  = 0.0f; p.mean[3]  = 0.0f;
    p.scale[0] = 1.0f; p.scale[1] = 1.0f; p.scale[2] = 1.0f; p.scale[3] = 1.0f;
    return p;
}

inline WINML_IMAGE_TENSOR_DESC WinMLTensorsDefaultImageLayout() noexcept
{
    WINML_IMAGE_TENSOR_DESC layout{};
    layout.dataType        = WINML_TENSOR_DATA_TYPE_FLOAT32;
    layout.layout          = WINML_TENSOR_LAYOUT_FORMAT_NCHW;
    layout.channelOrder    = WINML_TENSOR_CHANNEL_ORDER_RGB;
    layout.batchSize       = 1;
    layout.channels        = 3;
    layout.width           = 224;
    layout.height          = 224;
    // Identity (raw pixel values as float) is the least-opinionated default: the
    // SDK does not bake a dataset-specific normalization into the zero-config
    // path. Callers select their model's scheme explicitly via the one-line
    // presets - WinMLTensorsUnitNormalization() ([0,1]) or
    // WinMLTensorsImageNetNormalization() (torchvision classifiers).
    layout.normalization   = WinMLTensorsIdentityNormalization();
    return layout;
}

inline WINML_AUDIO_TENSOR_DESC WinMLTensorsDefaultAudioLayout() noexcept
{
    WINML_AUDIO_TENSOR_DESC layout{};
    layout.dataType        = WINML_TENSOR_DATA_TYPE_FLOAT32;
    layout.layout          = WINML_TENSOR_LAYOUT_FORMAT_NT;
    layout.channels        = 1;
    layout.sampleRate      = 16000;
    return layout;
}

inline WINML_TOKEN_TENSOR_DESC WinMLTensorsDefaultTokenLayout() noexcept
{
    WINML_TOKEN_TENSOR_DESC layout{};
    // INT64 matches the dominant convention for exported transformer models,
    // which commonly declare their token-id input as tensor(int64). INT32
    // remains available for models that request it.
    layout.dataType        = WINML_TENSOR_DATA_TYPE_INT64;
    layout.batchSize       = 1;
    return layout;
}

// Resolves a layout's quantization pointer into a single (mode, scale,
// zero-point) triple for per-tensor adapter paths that only consume a
// scalar quant schedule today. Adapters that need per-axis schedules
// should consume layout.quantization directly and surface
// HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED) for unsupported schedules.
struct WinMLTensorsResolvedQuantization
{
    WINML_TENSOR_QUANTIZATION_MODE mode;
    float                   scale;
    float                   zeroPoint;
};

template<typename T>
inline WinMLTensorsResolvedQuantization WinMLTensorsResolvePerTensorQuantization(
    const T& layout) noexcept
{
    WinMLTensorsResolvedQuantization out{};
    out.mode      = WINML_TENSOR_QUANTIZATION_MODE_NONE;
    out.scale     = 1.0f;
    out.zeroPoint = 0.0f;

    if (layout.quantization == nullptr)
    {
        return out;
    }

    out.mode = layout.quantization->mode;

    if (layout.quantization->scaleCount >= 1 && layout.quantization->scales != nullptr)
    {
        out.scale = layout.quantization->scales[0];
    }
    if (layout.quantization->zeroPointCount >= 1 && layout.quantization->zeroPoints != nullptr)
    {
        out.zeroPoint = layout.quantization->zeroPoints[0];
    }

    return out;
}

inline WINML_VIDEO_FRAME_METADATA WinMLTensorsEmptyVideoFrameMetadata() noexcept
{
    WINML_VIDEO_FRAME_METADATA m{};
    m.timestamp100Ns  = LLONG_MIN;
    m.duration100Ns   = LLONG_MIN;
    return m;
}

// WINML_TENSOR_REGION - multi-axis sub-region (ROI) of a tensor expressed
// in element units. Stays in headers because the factory method takes the
// underlying `starts[axisCount]` and `extents[axisCount]` arrays directly;
// this struct is purely a convenience for the inline wrapper below.
// `starts[i]` and `extents[i]` describe an axis-aligned slab for axis
// `i`; the resulting tensor's shape equals `extents`. Backed by
// IWinMLRawTensorFactory::CreateTensorFromRegion. A stride-aware copy materializes the
// selected sub-region into a freshly allocated tensor.
struct WINML_TENSOR_REGION
{
    UINT32 axisCount;
    UINT32 starts[8];
    UINT32 extents[8];
};

// Internal helpers used by inline adapters in this directory.
//
// These are deliberately verbose / non-clever to keep header-only behaviour
// predictable. They live inside `detail` and are not part of the public API.

namespace detail
{

// Deleter so CoTaskMem-allocated buffers can be owned by std::unique_ptr.
// CoTaskMemFree frees the whole block, so this also covers CoTaskMem arrays
// (accessed via get()[i]); the public SDK headers stay free of any WIL or
// hand-rolled smart-pointer dependency.
struct WinMLTensorsCoTaskMemDeleter
{
    void operator()(void* p) const noexcept
    {
        ::CoTaskMemFree(p);
    }
};

template <typename T>
using WinMLTensorsUniqueCoTaskMem = std::unique_ptr<T, WinMLTensorsCoTaskMemDeleter>;

inline HRESULT WinMLTensorsLockedFloatWrite(
    IWinMLTensor* tensor,
    const float*  source,
    UINT64        elementCount) noexcept
{
    if (tensor == nullptr || source == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLTensorDataLock> lock;
    // Request synchronized CPU access so the lock routes through a CPU
    // staging tensor when `tensor` is GPU-backed; the IWinMLTensorSynchronizedDataLock::Commit()
    // call below then uploads the staging contents back to the device-resident
    // buffer. On CPU tensors the flag is a no-op (direct buffer access) and
    // Commit() is gated to a no-op by the lock's QueryInterface.
    HRESULT hr = tensor->Lock(WINML_TENSOR_LOCK_MODE_WRITE,
                              WINML_TENSOR_LOCK_FLAG_ALLOW_SYNCHRONIZED_CPU_ACCESS,
                              lock.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    BYTE*  data = nullptr;
    UINT64 size = 0;
    hr = lock->GetData(&data, &size);
    if (SUCCEEDED(hr))
    {
        const UINT64 wanted = elementCount * sizeof(float);
        if (size < wanted)
        {
            hr = E_INVALIDARG;
        }
        else
        {
            memcpy(data, source, static_cast<size_t>(wanted));
        }
    }

    if (SUCCEEDED(hr))
    {
        Microsoft::WRL::ComPtr<IWinMLTensorSynchronizedDataLock> sync;
        if (SUCCEEDED(lock.As(&sync)))
        {
            hr = sync->Commit();
        }
    }

    return hr;
}

inline HRESULT WinMLTensorsLockedByteWrite(
    IWinMLTensor* tensor,
    const void*   source,
    UINT64        byteCount) noexcept
{
    if (tensor == nullptr || source == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLTensorDataLock> lock;
    // See WinMLTensorsLockedFloatWrite: synchronized CPU access is required
    // so GPU-backed destinations route through staging + Commit().
    HRESULT hr = tensor->Lock(WINML_TENSOR_LOCK_MODE_WRITE,
                              WINML_TENSOR_LOCK_FLAG_ALLOW_SYNCHRONIZED_CPU_ACCESS,
                              lock.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    BYTE*  data = nullptr;
    UINT64 size = 0;
    hr = lock->GetData(&data, &size);
    if (SUCCEEDED(hr))
    {
        if (size < byteCount)
        {
            hr = E_INVALIDARG;
        }
        else
        {
            memcpy(data, source, static_cast<size_t>(byteCount));
        }
    }

    if (SUCCEEDED(hr))
    {
        Microsoft::WRL::ComPtr<IWinMLTensorSynchronizedDataLock> sync;
        if (SUCCEEDED(lock.As(&sync)))
        {
            hr = sync->Commit();
        }
    }

    return hr;
}

inline HRESULT WinMLTensorsLockedRead(
    IWinMLTensor* tensor,
    BYTE**        outData,
    UINT64*       outSize,
    IWinMLTensorDataLock** outLock) noexcept
{
    if (tensor == nullptr || outData == nullptr || outSize == nullptr || outLock == nullptr)
    {
        return E_POINTER;
    }

    *outData = nullptr;
    *outSize = 0;
    *outLock = nullptr;

    Microsoft::WRL::ComPtr<IWinMLTensorDataLock> lock;
    HRESULT hr = tensor->Lock(WINML_TENSOR_LOCK_MODE_READ,
                              WINML_TENSOR_LOCK_FLAG_ALLOW_SYNCHRONIZED_CPU_ACCESS,
                              lock.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    BYTE*  data = nullptr;
    UINT64 size = 0;
    hr = lock->GetData(&data, &size);
    if (FAILED(hr))
    {
        return hr;
    }

    *outData = data;
    *outSize = size;
    *outLock = lock.Detach();
    return S_OK;
}

inline HRESULT WinMLTensorsCreateDeviceTensor(
    IWinMLExecutionTarget*      target,
    WINML_TENSOR_DATA_TYPE      dataType,
    const UINT64*               dims,
    UINT32                      dimCount,
    IWinMLTensor**              tensor) noexcept
{
    if (target == nullptr || dims == nullptr || tensor == nullptr)
    {
        return E_POINTER;
    }

    WINML_TENSOR_DESC desc{};
    desc.dataType        = dataType;
    desc.dimensionCount  = dimCount;
    desc.dimensions      = dims;

    Microsoft::WRL::ComPtr<IWinMLRawTensorFactory> factory;
    HRESULT hr = target->QueryInterface(IID_PPV_ARGS(&factory));
    if (FAILED(hr))
    {
        return hr;
    }

    return factory->CreateTensor(&desc, nullptr, 0, tensor);
}

template<typename T>
inline HRESULT WinMLTensorsGetFactory(
    _In_ IWinMLExecutionTarget* target,
    _COM_Outptr_ T** factory) noexcept
{
    if (factory == nullptr)
    {
        return E_POINTER;
    }
    *factory = nullptr;
    if (target == nullptr)
    {
        return E_POINTER;
    }
    return target->QueryInterface(__uuidof(T), reinterpret_cast<void**>(factory));
}

} // namespace detail

// Creates a fresh tensor whose contents are a sub-region of `source`.
// `region->axisCount` must equal `source`'s rank. The destination tensor's
// shape equals `region->extents`. See WINML_TENSOR_REGION for the contract.
inline HRESULT CreateTensorFromTensorRegion(
    _In_ IWinMLExecutionTarget*         target,
    _In_ IWinMLTensor*                  source,
    _In_ const WINML_TENSOR_REGION*     region,
    _COM_Outptr_ IWinMLTensor**         tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || source == nullptr || region == nullptr)
    {
        return E_POINTER;
    }
    if (region->axisCount == 0 || region->axisCount > 8)
    {
        return E_INVALIDARG;
    }

    Microsoft::WRL::ComPtr<IWinMLRawTensorFactory> factory;
    HRESULT hr = detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    return factory->CreateTensorFromRegion(
        source, region->starts, region->extents, region->axisCount, tensor);
}

} // namespace tensors
} // namespace winml
