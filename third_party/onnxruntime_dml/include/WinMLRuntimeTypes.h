// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLRuntimeTypes.h -- Supplemental types for WinML Runtime API
//
// Hand-authored types that are not expressible in MIDL.
// Include this header after including WinMLRuntime.h.

#ifndef WINML_RUNTIME_TYPES_H
#define WINML_RUNTIME_TYPES_H

#pragma once

#include <windows.h>

//
//  Flag Enum Operators
//
// DEFINE_ENUM_FLAG_OPERATORS is emitted by MIDL via cpp_quote for
// WINML_PIPELINE_EXECUTION_CAPABILITIES. This header ensures it is available in
// contexts where the MIDL-generated header is not used.
//

#ifndef WINML_RUNTIME_FLAG_OPERATORS_DEFINED
#define WINML_RUNTIME_FLAG_OPERATORS_DEFINED

#ifndef __midl
#ifdef __cplusplus

// Ensure DEFINE_ENUM_FLAG_OPERATORS is available
#ifndef DEFINE_ENUM_FLAG_OPERATORS
#define DEFINE_ENUM_FLAG_OPERATORS(ENUMTYPE)                                                                           \
    inline constexpr ENUMTYPE operator|(ENUMTYPE a, ENUMTYPE b)                                                        \
    {                                                                                                                  \
        return static_cast<ENUMTYPE>(static_cast<int>(a) | static_cast<int>(b));                                       \
    }                                                                                                                  \
    inline constexpr ENUMTYPE operator&(ENUMTYPE a, ENUMTYPE b)                                                        \
    {                                                                                                                  \
        return static_cast<ENUMTYPE>(static_cast<int>(a) & static_cast<int>(b));                                       \
    }                                                                                                                  \
    inline constexpr ENUMTYPE operator^(ENUMTYPE a, ENUMTYPE b)                                                        \
    {                                                                                                                  \
        return static_cast<ENUMTYPE>(static_cast<int>(a) ^ static_cast<int>(b));                                       \
    }                                                                                                                  \
    inline constexpr ENUMTYPE operator~(ENUMTYPE a)                                                                    \
    {                                                                                                                  \
        return static_cast<ENUMTYPE>(~static_cast<int>(a));                                                            \
    }                                                                                                                  \
    inline ENUMTYPE& operator|=(ENUMTYPE& a, ENUMTYPE b)                                                               \
    {                                                                                                                  \
        a = a | b;                                                                                                     \
        return a;                                                                                                      \
    }                                                                                                                  \
    inline ENUMTYPE& operator&=(ENUMTYPE& a, ENUMTYPE b)                                                               \
    {                                                                                                                  \
        a = a & b;                                                                                                     \
        return a;                                                                                                      \
    }                                                                                                                  \
    inline ENUMTYPE& operator^=(ENUMTYPE& a, ENUMTYPE b)                                                               \
    {                                                                                                                  \
        a = a ^ b;                                                                                                     \
        return a;                                                                                                      \
    }
#endif // DEFINE_ENUM_FLAG_OPERATORS

#endif // __cplusplus
#endif // __midl
#endif // WINML_RUNTIME_FLAG_OPERATORS_DEFINED

//
//  Inline Helpers
//

#ifdef __cplusplus

namespace WinML
{

//
// Helper to initialize a WINML_TENSOR_DESC with shape.
//
inline WINML_TENSOR_DESC MakeTensorDesc(_In_ WINML_TENSOR_DATA_TYPE dataType,
                                        _In_ UINT32 dimensionCount,
                                        _In_reads_(dimensionCount) const UINT64* dimensions)
{
    WINML_TENSOR_DESC param = {};
    param.dataType = dataType;
    param.dimensionCount = dimensionCount;
    param.dimensions = dimensions;
    return param;
}

//
// Helper to get the element size in bytes for a tensor data type.
// Returns 0 for unknown/unsupported types.
//
inline UINT32 GetTensorElementSize(_In_ WINML_TENSOR_DATA_TYPE dataType)
{
    switch (dataType)
    {
    case WINML_TENSOR_DATA_TYPE_UNDEFINED:
        return 0;
    case WINML_TENSOR_DATA_TYPE_FLOAT32:
        return 4;
    case WINML_TENSOR_DATA_TYPE_FLOAT16:
        return 2;
    case WINML_TENSOR_DATA_TYPE_BFLOAT16:
        return 2;
    case WINML_TENSOR_DATA_TYPE_INT8:
        return 1;
    case WINML_TENSOR_DATA_TYPE_UINT8:
        return 1;
    case WINML_TENSOR_DATA_TYPE_INT16:
        return 2;
    case WINML_TENSOR_DATA_TYPE_UINT16:
        return 2;
    case WINML_TENSOR_DATA_TYPE_INT32:
        return 4;
    case WINML_TENSOR_DATA_TYPE_UINT32:
        return 4;
    case WINML_TENSOR_DATA_TYPE_INT64:
        return 8;
    case WINML_TENSOR_DATA_TYPE_UINT64:
        return 8;
    case WINML_TENSOR_DATA_TYPE_FLOAT64:
        return 8;
    case WINML_TENSOR_DATA_TYPE_BOOL:
        return 1;
    case WINML_TENSOR_DATA_TYPE_INT4:
    case WINML_TENSOR_DATA_TYPE_UINT4:
        return 0; // Sub-byte packed type; use GetTensorByteSize for buffer sizing
    default:
        return 0;
    }
}

//
// Returns true for sub-byte packed tensor data types (INT4/UINT4).
// These types pack 2 elements per byte and require special byte-size calculation.
//
inline bool IsSubByteType(_In_ WINML_TENSOR_DATA_TYPE dataType)
{
    return dataType == WINML_TENSOR_DATA_TYPE_INT4 ||
           dataType == WINML_TENSOR_DATA_TYPE_UINT4;
}

//
// Helper to compute the total byte size of a tensor from its descriptor.
// Returns 0 for unsupported types. Scalar tensors (dimensionCount == 0) have 1 element.
//
inline UINT64 GetTensorByteSize(_In_ const WINML_TENSOR_DESC* param)
{
    if (param == nullptr)
    {
        return 0;
    }

    bool isSubByte = IsSubByteType(param->dataType);
    UINT32 elementSize = GetTensorElementSize(param->dataType);
    if (elementSize == 0 && !isSubByte)
    {
        return 0;
    }

    // Scalar tensor (0 dimensions) still has 1 element
    if (param->dimensionCount == 0 || param->dimensions == nullptr)
    {
        return isSubByte ? 1 : elementSize;
    }

    UINT64 totalElements = 1;
    for (UINT32 i = 0; i < param->dimensionCount; ++i)
    {
        if (param->dimensions[i] == 0)
        {
            return 0;
        }

        UINT64 prev = totalElements;
        totalElements *= param->dimensions[i];
        if (totalElements / param->dimensions[i] != prev)
        {
            return 0; // overflow
        }
    }

    if (isSubByte)
    {
        return (totalElements + 1) / 2;
    }

    UINT64 result = totalElements * elementSize;
    if (result / elementSize != totalElements)
    {
        return 0; // overflow
    }

    return result;
}
} // namespace WinML

#endif // __cplusplus

#endif // WINML_RUNTIME_TYPES_H
