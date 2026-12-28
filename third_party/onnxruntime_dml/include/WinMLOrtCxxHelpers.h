// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLOrtCxxHelpers.h -- ORT C++ API to WinML tensor conversion
//
// Converts Ort::Value tensors to caller-owned IWinMLTensor pointers. Data is
// copied into a new WinML tensor created on a CPU execution target.

#pragma once

#ifndef WINML_ORT_CXX_HELPERS_H
#define WINML_ORT_CXX_HELPERS_H

#include <WinMLOrtHelpers.h>
#include <WinMLRuntimeTypes.h>
#include <onnxruntime_cxx_api.h>

inline IWinMLTensor* WinMLCreateTensorFromOrtValue(_In_ Ort::Value& ortValue)
{
    if (!ortValue.IsTensor())
    {
        ORT_CXX_API_THROW("WinMLCreateTensorFromOrtValue requires a tensor Ort::Value.", ORT_INVALID_ARGUMENT);
    }

    auto typeInfo = ortValue.GetTensorTypeAndShapeInfo();
    ONNXTensorElementDataType elemType = typeInfo.GetElementType();

    WINML_TENSOR_DATA_TYPE winmlType = WinML::Ort::MapOrtElementType(static_cast<int>(elemType));
    if (winmlType == static_cast<WINML_TENSOR_DATA_TYPE>(-1))
    {
        ORT_CXX_API_THROW("Unsupported ORT tensor element type.", ORT_INVALID_ARGUMENT);
    }

    std::vector<int64_t> ortShape = typeInfo.GetShape();
    std::vector<UINT64> winmlDims(ortShape.size());
    for (size_t i = 0; i < ortShape.size(); ++i)
    {
        winmlDims[i] = static_cast<UINT64>(ortShape[i]);
    }

    void* dataPtr = ortValue.GetTensorMutableData<void>();

    WINML_TENSOR_DESC desc = {};
    desc.dataType = winmlType;
    desc.dimensionCount = static_cast<UINT32>(winmlDims.size());
    desc.dimensions = winmlDims.data();

    UINT64 byteSize = WinML::GetTensorByteSize(&desc);
    if (byteSize == 0 && desc.dimensionCount > 0)
    {
        ORT_CXX_API_THROW("Invalid ORT tensor shape.", ORT_INVALID_ARGUMENT);
    }

    IWinMLTensor* tensor = nullptr;
    HRESULT hr = WinML::Ort::CreateTensor(&desc, dataPtr, byteSize, &tensor);
    if (FAILED(hr))
    {
        ORT_CXX_API_THROW("Windows ML tensor creation failed.", ORT_FAIL);
    }

    return tensor;
}

#endif // WINML_ORT_CXX_HELPERS_H
