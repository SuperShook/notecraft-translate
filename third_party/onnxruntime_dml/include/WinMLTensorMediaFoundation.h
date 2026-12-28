// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensorMediaFoundation.h - Media Foundation IMFSample / IMF2DBuffer2
// adapters.
//
// Surface: forward direction implemented for NV12 (4:2:0) samples via
// IWinMLImageTensorFactory::CreateTensorFromMFSampleNV12.
//
// Geometry contract: callers populate `metadata->sourceWidth` and
// `metadata->sourceHeight`. The convenience helper
// `mf::ReadNV12MetadataFromMediaType` reads those (plus the optional
// `MF_MT_DEFAULT_STRIDE`) off an IMFMediaType - the canonical MF idiom.
// `metadata->sourceStride` may be 0; the adapter prefers the pitch
// reported by IMF2DBuffer2::Lock2DSize / IMF2DBuffer::Lock2D over the
// caller-supplied value when a 2D fast-path is available, and falls back
// to the caller value (defaulting to width) for plain IMFMediaBuffer
// samples. Hardware-decoded NV12 samples therefore never pay a
// ConvertToContiguousBuffer copy on the hot loop.
//
// Hot-loop variant (WriteTensorFromMFSample) and reverse direction
// (CreateMFSampleFromTensor) are wired through the same factory
// (IWinMLImageTensorFactory::WriteTensorFromMFSampleNV12 and
// IWinMLImageTensorFactory::CreateMFSampleFromTensorNV12 respectively).
// Non-NV12 input formats remain follow-up work (returning
// DXGI_ERROR_UNSUPPORTED from the underlying raw helpers).

#pragma once

#include <Windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfobjects.h>
#include <wrl/client.h>

#include <winml/tensors/WinMLTensorCommon.h>

namespace winml
{
namespace tensors
{
namespace mf
{

// Convenience helper: derive NV12 geometry from an IMFMediaType (the
// canonical MF idiom used in production camera and streaming code).
//
//   metadata->sourceWidth, sourceHeight  : MF_MT_FRAME_SIZE (required).
//   metadata->sourceStride               : MF_MT_DEFAULT_STRIDE when
//                                          present and positive; else
//                                          falls back to
//                                          MFGetStrideForBitmapInfoHeader
//                                          (same fallback `win32client`
//                                          uses). The adapter prefers
//                                          IMF2DBuffer2 pitch over the
//                                          metadata-derived stride when
//                                          a 2D fast-path is available,
//                                          so this value matters most
//                                          for the plain
//                                          IMFMediaBuffer::Lock fallback
//                                          where row padding would
//                                          otherwise be misread.
//
// Returns MF_E_INVALIDMEDIATYPE for non-NV12 media types and for
// bottom-up (negative MF_MT_DEFAULT_STRIDE) media types.
//
// All other WINML_VIDEO_FRAME_METADATA fields are left untouched. Seed with
// WinMLTensorsEmptyVideoFrameMetadata() if starting fresh.
inline HRESULT ReadNV12MetadataFromMediaType(
    _In_ IMFMediaType*                mediaType,
    _Inout_ WINML_VIDEO_FRAME_METADATA*    metadata) noexcept
{
    if (mediaType == nullptr || metadata == nullptr)
    {
        return E_POINTER;
    }

    GUID subtype = {};
    HRESULT hr = mediaType->GetGUID(MF_MT_SUBTYPE, &subtype);
    if (FAILED(hr))
    {
        return hr;
    }
    if (subtype != MFVideoFormat_NV12)
    {
        return MF_E_INVALIDMEDIATYPE;
    }

    UINT32 width  = 0;
    UINT32 height = 0;
    hr = MFGetAttributeSize(mediaType, MF_MT_FRAME_SIZE, &width, &height);
    if (FAILED(hr))
    {
        return hr;
    }
    metadata->sourceWidth  = width;
    metadata->sourceHeight = height;

    LONG strideSigned = 0;
    UINT32 strideRaw  = 0;
    if (SUCCEEDED(mediaType->GetUINT32(MF_MT_DEFAULT_STRIDE, &strideRaw)))
    {
        strideSigned = static_cast<LONG>(strideRaw);
    }
    else
    {
        // Production fallback (matches win32client/CameraDevice.cpp):
        // compute the default stride for the subtype + width when the
        // attribute is missing. Returns the same negative-pitch sign
        // convention as MF_MT_DEFAULT_STRIDE for bottom-up sources.
        const HRESULT hrStride = MFGetStrideForBitmapInfoHeader(
            subtype.Data1, width, &strideSigned);
        if (FAILED(hrStride))
        {
            // Stride couldn't be derived; leave caller-supplied value
            // (typically 0 -> adapter will default to width).
            return S_OK;
        }
    }

    if (strideSigned > 0)
    {
        metadata->sourceStride = static_cast<UINT32>(strideSigned);
    }
    else if (strideSigned < 0)
    {
        // Bottom-up NV12 surfaces are not supported in v1.
        return MF_E_INVALIDMEDIATYPE;
    }
    return S_OK;
}

// Companion to ReadNV12MetadataFromMediaType: populate an existing
// IMFMediaType so a downstream Source Writer / MFT input stream can be
// negotiated for NV12 of `metadata->sourceWidth` x `metadata->sourceHeight`.
// Sets:
//   MF_MT_MAJOR_TYPE     = MFMediaType_Video
//   MF_MT_SUBTYPE        = MFVideoFormat_NV12
//   MF_MT_FRAME_SIZE     = sourceWidth x sourceHeight
//   MF_MT_DEFAULT_STRIDE = sourceStride when non-zero (otherwise omitted
//                          so the allocator picks a default per the
//                          subtype + width).
//   MF_MT_INTERLACE_MODE = MFVideoInterlace_Progressive
// Caller is responsible for setting any additional attributes the
// destination stream needs (PIXEL_ASPECT_RATIO, FRAME_RATE, etc.).
// Leaves attributes the caller has already set untouched unless they
// would conflict with the canonical NV12 values above.
inline HRESULT WriteNV12MetadataToMediaType(
    _In_ const WINML_VIDEO_FRAME_METADATA* metadata,
    _Inout_ IMFMediaType*             mediaType) noexcept
{
    if (metadata == nullptr || mediaType == nullptr)
    {
        return E_POINTER;
    }
    if (metadata->sourceWidth == 0 || metadata->sourceHeight == 0)
    {
        return E_INVALIDARG;
    }

    HRESULT hr = mediaType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = mediaType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = MFSetAttributeSize(mediaType, MF_MT_FRAME_SIZE,
                            metadata->sourceWidth, metadata->sourceHeight);
    if (FAILED(hr))
    {
        return hr;
    }

    hr = mediaType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    if (FAILED(hr))
    {
        return hr;
    }

    if (metadata->sourceStride != 0)
    {
        hr = mediaType->SetUINT32(MF_MT_DEFAULT_STRIDE, metadata->sourceStride);
        if (FAILED(hr))
        {
            return hr;
        }
    }

    return S_OK;
}

inline HRESULT CreateTensorFromMFSample(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IMFSample*                      sample,
    _In_ const WINML_IMAGE_TENSOR_DESC*  desc,
    _In_ const WINML_VIDEO_FRAME_METADATA* metadata,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || sample == nullptr || desc == nullptr || metadata == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLImageTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    hr = factory->CreateTensorFromMFSampleNV12(
        sample, desc, metadata, tensor);
    return hr;
}

// Hot-loop variant: writes the converted NV12 frame into a caller-allocated
// `destination` tensor (no per-call allocation). `destination` must already
// be NCHW float32 [1, channels, H, W] matching the resolved layout. Intended
// for 30/60Hz webcam loops where the tensor is allocated once and reused
// every frame.
inline HRESULT WriteTensorFromMFSample(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IMFSample*                      sample,
    _In_ const WINML_IMAGE_TENSOR_DESC*  desc,
    _In_     const WINML_VIDEO_FRAME_METADATA* metadata,
    _Inout_ IWinMLTensor*                destination) noexcept
{
    if (target == nullptr || sample == nullptr || desc == nullptr || destination == nullptr ||
        metadata == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLImageTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    hr = factory->WriteTensorFromMFSampleNV12(
        sample, desc, metadata, destination);
    return hr;
}

// Reverse direction: pack a float32 NCHW [1, 3 or 4, H, W] tensor back
// into an IMFSample (Y plane + half-height interleaved UV plane, BT.709
// studio range, 4:2:0 chroma). When `metadata` is provided, the sample's
// IMFSample::SetSampleTime / SetSampleDuration are populated. When
// `mediaType` is non-null it must describe NV12 of the same geometry;
// the buffer is then allocated via MFCreateMediaBufferFromMediaType so
// the MF allocator chooses a stride/alignment compatible with a
// downstream Source Writer / MFT input stream (avoiding a re-shape
// copy in the next stage). When `mediaType` is null the buffer is a
// plain contiguous MFCreateMemoryBuffer (width*height*3/2 bytes).
inline HRESULT CreateMFSampleFromTensor(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTensor*                   tensor,
    _In_ const WINML_IMAGE_TENSOR_DESC*  desc,
    _In_opt_ const WINML_VIDEO_FRAME_METADATA* metadata,
    _In_opt_ IMFMediaType*               mediaType,
    _COM_Outptr_ IMFSample**             sample) noexcept
{
    if (sample == nullptr)
    {
        return E_POINTER;
    }
    *sample = nullptr;
    if (target == nullptr || tensor == nullptr || desc == nullptr)
    {
        return E_POINTER;
    }

    Microsoft::WRL::ComPtr<IWinMLImageTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    Microsoft::WRL::ComPtr<IUnknown> sampleUnk;
    hr = factory->CreateMFSampleFromTensorNV12(
        tensor, desc, metadata, mediaType, sampleUnk.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    hr = sampleUnk->QueryInterface(IID_PPV_ARGS(sample));
    return hr;
}

} // namespace mf
} // namespace tensors
} // namespace winml
