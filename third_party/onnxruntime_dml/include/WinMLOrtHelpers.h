// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLOrtHelpers.h -- ORT C API to WinML tensor conversion
//
// Converts ORT C API tensor values to IWinMLTensor. Data is copied into a
// new tensor created on a CPU execution target.

#pragma once

#ifndef WINML_ORT_HELPERS_H
#define WINML_ORT_HELPERS_H

#include <onnxruntime_c_api.h>
#include <WinMLRuntime.h>
#include <WinMLTensorFactory.h>
#include <WinMLRuntimeTypes.h>
#include <cstddef>
#include <vector>

struct IWinMLTensor;
struct WINML_TENSOR_DESC;

namespace WinML
{
namespace Ort
{

// Maps ONNXTensorElementDataType to WINML_TENSOR_DATA_TYPE.
// Returns -1 (cast to WINML_TENSOR_DATA_TYPE) for unsupported types.
inline WINML_TENSOR_DATA_TYPE MapOrtElementType(int ortElementType)
{
    switch (ortElementType)
    {
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT:
        return WINML_TENSOR_DATA_TYPE_FLOAT32;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT8:
        return WINML_TENSOR_DATA_TYPE_UINT8;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT8:
        return WINML_TENSOR_DATA_TYPE_INT8;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT16:
        return WINML_TENSOR_DATA_TYPE_UINT16;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT16:
        return WINML_TENSOR_DATA_TYPE_INT16;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32:
        return WINML_TENSOR_DATA_TYPE_INT32;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64:
        return WINML_TENSOR_DATA_TYPE_INT64;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_BOOL:
        return WINML_TENSOR_DATA_TYPE_BOOL;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT16:
        return WINML_TENSOR_DATA_TYPE_FLOAT16;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_DOUBLE:
        return WINML_TENSOR_DATA_TYPE_FLOAT64;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT32:
        return WINML_TENSOR_DATA_TYPE_UINT32;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT64:
        return WINML_TENSOR_DATA_TYPE_UINT64;
    case ONNX_TENSOR_ELEMENT_DATA_TYPE_BFLOAT16:
        return WINML_TENSOR_DATA_TYPE_BFLOAT16;
    default:
        return static_cast<WINML_TENSOR_DATA_TYPE>(-1);
    }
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

    IWinMLRuntime* runtime = nullptr;
    HRESULT hr = WinMLCreateRuntime(
        __uuidof(IWinMLRuntime),
        reinterpret_cast<void**>(&runtime));
    if (FAILED(hr))
    {
        return hr;
    }

    IWinMLExecutionTarget* target = nullptr;
    hr = runtime->CreateCpuExecutionTarget(&target);
    if (SUCCEEDED(hr))
    {
        IWinMLRawTensorFactory* factory = nullptr;
        hr = target->QueryInterface(
            __uuidof(IWinMLRawTensorFactory),
            reinterpret_cast<void**>(&factory));
        if (SUCCEEDED(hr))
        {
            hr = factory->CreateTensor(
                desc,
                data,
                dataSize,
                tensor);
            factory->Release();
        }

        target->Release();
    }

    runtime->Release();
    return hr;
}
} // namespace Ort
} // namespace WinML

inline HRESULT
WinMLCreateTensorFromOrtValue(_In_ const OrtApi* ortApi, _In_ OrtValue* ortValue, _COM_Outptr_ IWinMLTensor** tensor)
{
    if (!ortApi || !ortValue || !tensor)
    {
        return E_POINTER;
    }

    *tensor = nullptr;

    // Verify this is a tensor
    int isTensor = 0;
    OrtStatus* status = ortApi->IsTensor(ortValue, &isTensor);
    if (status != nullptr)
    {
        ortApi->ReleaseStatus(status);
        return E_INVALIDARG;
    }

    if (!isTensor)
    {
        return E_INVALIDARG;
    }

    // Get type and shape info
    OrtTensorTypeAndShapeInfo* typeInfo = nullptr;
    status = ortApi->GetTensorTypeAndShape(ortValue, &typeInfo);
    if (status != nullptr)
    {
        ortApi->ReleaseStatus(status);
        return E_FAIL;
    }

    // Get element type
    ONNXTensorElementDataType elemType = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
    status = ortApi->GetTensorElementType(typeInfo, &elemType);
    if (status != nullptr)
    {
        ortApi->ReleaseTensorTypeAndShapeInfo(typeInfo);
        ortApi->ReleaseStatus(status);
        return E_FAIL;
    }

    WINML_TENSOR_DATA_TYPE winmlType = WinML::Ort::MapOrtElementType(static_cast<int>(elemType));
    if (winmlType == static_cast<WINML_TENSOR_DATA_TYPE>(-1))
    {
        ortApi->ReleaseTensorTypeAndShapeInfo(typeInfo);
        return E_INVALIDARG;
    }

    // Get dimensions
    size_t dimCount = 0;
    status = ortApi->GetDimensionsCount(typeInfo, &dimCount);
    if (status != nullptr)
    {
        ortApi->ReleaseTensorTypeAndShapeInfo(typeInfo);
        ortApi->ReleaseStatus(status);
        return E_FAIL;
    }

    std::vector<int64_t> ortDims(dimCount);
    if (dimCount > 0)
    {
        status = ortApi->GetDimensions(typeInfo, ortDims.data(), dimCount);
        if (status != nullptr)
        {
            ortApi->ReleaseTensorTypeAndShapeInfo(typeInfo);
            ortApi->ReleaseStatus(status);
            return E_FAIL;
        }
    }

    ortApi->ReleaseTensorTypeAndShapeInfo(typeInfo);

    // Convert int64_t dims to UINT64
    std::vector<UINT64> winmlDims(dimCount);
    for (size_t i = 0; i < dimCount; ++i)
    {
        winmlDims[i] = static_cast<UINT64>(ortDims[i]);
    }

    // Get data pointer (zero-copy)
    void* dataPtr = nullptr;
    status = ortApi->GetTensorMutableData(ortValue, &dataPtr);
    if (status != nullptr)
    {
        ortApi->ReleaseStatus(status);
        return E_FAIL;
    }

    // Compute total byte size
    WINML_TENSOR_DESC desc = {};
    desc.dataType = winmlType;
    desc.dimensionCount = static_cast<UINT32>(dimCount);
    desc.dimensions = winmlDims.data();

    UINT64 byteSize = WinML::GetTensorByteSize(&desc);
    if (byteSize == 0 && desc.dimensionCount > 0)
    {
        return E_INVALIDARG;
    }

    return WinML::Ort::CreateTensor(&desc, dataPtr, byteSize, tensor);
}

#endif // WINML_ORT_HELPERS_H
