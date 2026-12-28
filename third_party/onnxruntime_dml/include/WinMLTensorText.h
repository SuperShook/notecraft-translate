// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensorText.h - Text & document tensorization adapters.
//
// Header-only inline. Wraps IWinMLTokenizer (see WinMLTokenizer.h /
// WinMLCreateTokenizerFromFile) - the SDK does not implement tokenization
// itself.
//
// All adapters return INT64 (default) or INT32 token tensors (consistent with
// the runtime tokenizer + sampler conventions).

#pragma once

#include <Windows.h>
#include <objbase.h>
#include <intsafe.h>
#include <memory>

#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

#include <winml/tensors/WinMLTensorCommon.h>

// Forward-declare the tokenizer interface so this header does not require
// callers to include <WinMLTokenizer.h> if they only want the file-based
// tensorizer overloads.
struct IWinMLTokenizer;

namespace winml
{
namespace tensors
{
namespace text
{

namespace detail
{

inline UINT32 WinMLTensorsUtf8ToUtf16(
    const char* utf8,
    int         utf8Length,
    PWSTR       out,
    UINT32      outCapacity) noexcept
{
    const int wide = MultiByteToWideChar(CP_UTF8, 0, utf8, utf8Length, out, outCapacity);
    return (wide > 0) ? static_cast<UINT32>(wide) : 0;
}

inline HRESULT WinMLTensorsReadEntireFile(
    PCWSTR  path,
    BYTE**  outBuffer,
    UINT64* outSize) noexcept
{
    if (path == nullptr || outBuffer == nullptr || outSize == nullptr)
    {
        return E_POINTER;
    }
    *outBuffer = nullptr;
    *outSize = 0;

    Microsoft::WRL::Wrappers::FileHandle file(
        CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr,
                    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
    if (!file.IsValid())
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file.Get(), &size))
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    if (size.QuadPart < 0 || static_cast<ULONGLONG>(size.QuadPart) > 0x7FFFFFFFull)
    {
        return E_OUTOFMEMORY;
    }

    const DWORD bytes = static_cast<DWORD>(size.QuadPart);
    std::unique_ptr<BYTE[]> buffer(new (std::nothrow) BYTE[bytes + 2]);
    if (buffer == nullptr)
    {
        return E_OUTOFMEMORY;
    }

    DWORD read = 0;
    if (!ReadFile(file.Get(), buffer.get(), bytes, &read, nullptr) || read != bytes)
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    // Null-terminate (1 or 2 bytes; we always have +2 slack).
    buffer[bytes]     = 0;
    buffer[bytes + 1] = 0;

    *outBuffer = buffer.release();
    *outSize   = bytes;
    return S_OK;
}

inline HRESULT WinMLTensorsBytesToWide(
    const BYTE* bytes,
    UINT64      byteCount,
    PWSTR*      out) noexcept
{
    if (bytes == nullptr || out == nullptr)
    {
        return E_POINTER;
    }
    *out = nullptr;

    // BOM detection.
    if (byteCount >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE)
    {
        if (((byteCount - 2) % 2) != 0)
        {
            return E_INVALIDARG;
        }

        const UINT64 charCount = (byteCount - 2) / 2;
        PWSTR buffer = static_cast<PWSTR>(CoTaskMemAlloc((charCount + 1) * sizeof(WCHAR)));
        if (buffer == nullptr)
        {
            return E_OUTOFMEMORY;
        }
        memcpy(buffer, bytes + 2, static_cast<size_t>(charCount * 2));
        buffer[charCount] = 0;
        *out = buffer;
        return S_OK;
    }

    const BYTE* start = bytes;
    UINT64      count = byteCount;
    if (byteCount >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)
    {
        start += 3;
        count -= 3;
    }

    if (count == 0)
    {
        PWSTR empty = static_cast<PWSTR>(CoTaskMemAlloc(sizeof(WCHAR)));
        if (empty == nullptr)
        {
            return E_OUTOFMEMORY;
        }

        empty[0] = 0;
        *out = empty;
        return S_OK;
    }

    if (count > static_cast<UINT64>(INT_MAX))
    {
        return E_INVALIDARG;
    }

    const int wide = MultiByteToWideChar(CP_UTF8, 0,
        reinterpret_cast<const char*>(start), static_cast<int>(count), nullptr, 0);
    if (wide <= 0)
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    PWSTR bufferPtr = static_cast<PWSTR>(CoTaskMemAlloc((static_cast<UINT64>(wide) + 1) * sizeof(WCHAR)));
    if (bufferPtr == nullptr)
    {
        return E_OUTOFMEMORY;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<WCHAR> buffer(bufferPtr);
    const int converted = MultiByteToWideChar(CP_UTF8, 0, reinterpret_cast<const char*>(start),
                                              static_cast<int>(count), buffer.get(), wide);
    if (converted != wide)
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    buffer.get()[wide] = 0;
    *out = buffer.release();
    return S_OK;
}

inline HRESULT WinMLTensorsTokenTensorFromIds(
    IWinMLExecutionTarget*      target,
    const UINT32*               tokenIds,
    UINT32                      tokenCount,
    const WINML_TOKEN_TENSOR_DESC* desc,
    IWinMLTensor**              tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr)
    {
        return E_POINTER;
    }

    // The token-id -> INT32/INT64 tensor packing lives in the runtime DLL
    // behind IWinMLTextTensorFactory::CreateTokenTensor so this header carries no
    // conversion logic and stays serviceable through a DLL update.
    Microsoft::WRL::ComPtr<IWinMLTextTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    return factory->CreateTokenTensor(tokenIds, tokenCount, desc, tensor);
}

} // namespace detail

// We need IWinMLTokenizer's vtable. The full header lives in
// <WinMLTokenizer.h>. Pull it in lazily so callers that only want the
// types defined above don't need to link to it.
} // namespace text
} // namespace tensors
} // namespace winml

#include <WinMLTokenizer.h>

namespace winml
{
namespace tensors
{
namespace text
{

inline HRESULT CreateTokenTensorFromUtf16(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTokenizer*                tokenizer,
    _In_z_ PCWSTR                        text,
    _In_opt_ const WINML_TOKEN_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || tokenizer == nullptr || text == nullptr)
    {
        return E_POINTER;
    }

    UINT32  count = 0;
    UINT32* idsPtr = nullptr;
    HRESULT hr = tokenizer->Encode(
        text,
        WINML_TOKENIZER_ENCODE_FLAG_ADD_SPECIAL_TOKENS,
        &count,
        &idsPtr);
    if (FAILED(hr))
    {
        return hr;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<UINT32> ids(idsPtr);
    return detail::WinMLTensorsTokenTensorFromIds(target, ids.get(), count, desc, tensor);
}

inline HRESULT CreateTokenTensorFromUtf8(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTokenizer*                tokenizer,
    _In_z_ PCSTR                         text,
    _In_opt_ const WINML_TOKEN_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || tokenizer == nullptr || text == nullptr)
    {
        return E_POINTER;
    }

    const int wide = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (wide <= 0)
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    PWSTR bufferPtr = static_cast<PWSTR>(CoTaskMemAlloc(static_cast<size_t>(wide) * sizeof(WCHAR)));
    if (bufferPtr == nullptr)
    {
        return E_OUTOFMEMORY;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<WCHAR> buffer(bufferPtr);
    const int converted = MultiByteToWideChar(CP_UTF8, 0, text, -1, buffer.get(), wide);
    if (converted != wide)
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    return CreateTokenTensorFromUtf16(target, tokenizer, buffer.get(), desc, tensor);
}

inline HRESULT CreateTokenTensorFromFile(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTokenizer*                tokenizer,
    _In_z_ PCWSTR                        path,
    _In_opt_ const WINML_TOKEN_TENSOR_DESC* desc,
    _COM_Outptr_ IWinMLTensor**          tensor) noexcept
{
    if (tensor == nullptr)
    {
        return E_POINTER;
    }
    *tensor = nullptr;
    if (target == nullptr || tokenizer == nullptr || path == nullptr)
    {
        return E_POINTER;
    }

    BYTE*  rawPtr = nullptr;
    UINT64 size = 0;
    HRESULT hr = detail::WinMLTensorsReadEntireFile(path, &rawPtr, &size);
    if (FAILED(hr))
    {
        return hr;
    }

    std::unique_ptr<BYTE[]> raw(rawPtr);

    PWSTR widePtr = nullptr;
    hr = detail::WinMLTensorsBytesToWide(raw.get(), size, &widePtr);
    raw.reset();
    if (FAILED(hr))
    {
        return hr;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<WCHAR> wide(widePtr);
    return CreateTokenTensorFromUtf16(target, tokenizer, wide.get(), desc, tensor);
}

// ExtractFileToUtf16 - lower-level helper that reads a UTF-8 / UTF-16
// text file from disk and returns a wide string without tokenizing it.
// Useful for callers that want to inspect or post-process the extracted
// text before feeding it to a tokenizer (chunk for RAG, strip
// boilerplate, language detection).
//
// Recognized inputs: UTF-8 with or without BOM, UTF-16LE with BOM. Other
// formats (PDF, DOCX, OCR over scanned images) are explicit non-goals for
// the tensorization adapter layer; compose those from existing primitives
// (winml::tensors::wic for rasterization, IWinMLPipeline for an OCR
// model, then this adapter for tokenization).
//
// Caller frees *outText with CoTaskMemFree.
inline HRESULT ExtractFileToUtf16(
    _In_z_   PCWSTR                      path,
    _Outptr_result_z_ PWSTR*             outText) noexcept
{
    if (outText == nullptr)
    {
        return E_POINTER;
    }
    *outText = nullptr;
    if (path == nullptr)
    {
        return E_POINTER;
    }

    BYTE*  rawPtr = nullptr;
    UINT64 size = 0;
    HRESULT hr = detail::WinMLTensorsReadEntireFile(path, &rawPtr, &size);
    if (FAILED(hr))
    {
        return hr;
    }

    std::unique_ptr<BYTE[]> raw(rawPtr);
    return detail::WinMLTensorsBytesToWide(raw.get(), size, outText);
}

inline HRESULT DecodeTokenTensorToUtf16(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTokenizer*                tokenizer,
    _In_ IWinMLTensor*                   tensor,
    _Out_writes_z_(charCapacity) PWSTR   buffer,
    _In_ UINT32                          charCapacity,
    _Out_ UINT32*                        charsWritten) noexcept
{
    if (buffer == nullptr || charsWritten == nullptr || tokenizer == nullptr ||
        tensor == nullptr || target == nullptr)
    {
        return E_POINTER;
    }
    *charsWritten = 0;
    if (charCapacity == 0)
    {
        return E_INVALIDARG;
    }
    buffer[0] = 0;

    // The tensor -> token-id extraction (INT32/INT64 unpack, bounds and range
    // checks) lives in the runtime DLL behind
    // IWinMLTextTensorFactory::ReadTokenIdsFromTensor; the tokenizer (itself a
    // serviceable COM object) decodes the ids back to text here.
    Microsoft::WRL::ComPtr<IWinMLTextTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    UINT32  tokenCount = 0;
    UINT32* ids32Ptr   = nullptr;
    hr = factory->ReadTokenIdsFromTensor(tensor, &tokenCount, &ids32Ptr);
    if (FAILED(hr))
    {
        return hr;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<UINT32> ids32(ids32Ptr);

    PWSTR decodedPtr = nullptr;
    hr = tokenizer->Decode(
        ids32.get(),
        tokenCount,
        WINML_TOKENIZER_DECODE_FLAG_SKIP_SPECIAL_TOKENS,
        &decodedPtr);
    if (FAILED(hr))
    {
        return hr;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<WCHAR> decoded(decodedPtr);

    const size_t decodedLen = wcslen(decoded.get());
    if (decodedLen + 1 > charCapacity)
    {
        return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    }

    wcscpy_s(buffer, charCapacity, decoded.get());
    *charsWritten = static_cast<UINT32>(decodedLen);
    return S_OK;
}

inline HRESULT DecodeTokenTensorToHeapString(
    _In_ IWinMLExecutionTarget*          target,
    _In_ IWinMLTokenizer*                tokenizer,
    _In_ IWinMLTensor*                   tensor,
    _Outptr_result_z_ PWSTR*             buffer) noexcept
{
    if (buffer == nullptr)
    {
        return E_POINTER;
    }
    *buffer = nullptr;
    if (tokenizer == nullptr || tensor == nullptr || target == nullptr)
    {
        return E_POINTER;
    }

    // Tensor -> token-id extraction lives in the runtime DLL behind
    // IWinMLTextTensorFactory::ReadTokenIdsFromTensor; the tokenizer decodes here.
    Microsoft::WRL::ComPtr<IWinMLTextTensorFactory> factory;
    HRESULT hr = ::winml::tensors::detail::WinMLTensorsGetFactory(target, factory.GetAddressOf());
    if (FAILED(hr))
    {
        return hr;
    }

    if (!factory)
    {
        return E_NOINTERFACE;
    }

    UINT32  tokenCount = 0;
    UINT32* ids32Ptr   = nullptr;
    hr = factory->ReadTokenIdsFromTensor(tensor, &tokenCount, &ids32Ptr);
    if (FAILED(hr))
    {
        return hr;
    }

    ::winml::tensors::detail::WinMLTensorsUniqueCoTaskMem<UINT32> ids32(ids32Ptr);
    return tokenizer->Decode(
        ids32.get(),
        tokenCount,
        WINML_TOKENIZER_DECODE_FLAG_SKIP_SPECIAL_TOKENS,
        buffer);
}

// CreateTokenTensorFromFile (above) reads UTF-8 / UTF-16 text from a
// file path and returns a token tensor. For callers that need binary
// document formats (PDF, DOCX, OCR over scanned images), compose the
// existing primitives: winml::tensors::wic for rasterization,
// IWinMLPipeline for an OCR model, then this adapter for tokenization.
// The tensorization adapter layer intentionally does not wrap other
// Windows components such as Windows.Data.Pdf or Windows.Media.Ocr.

} // namespace text
} // namespace tensors
} // namespace winml
