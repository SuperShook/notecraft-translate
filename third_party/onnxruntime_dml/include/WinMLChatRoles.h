// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLChatRoles.h -- C++ names for the well-known conversation roles accepted
// by WINML_CHAT_MESSAGE::role.
//
// The ABI form is the WINML_CHAT_ROLE_* macros in the generated
// WinMLTokenizer.h, which are usable from both C and C++. This header adds the
// C++ spelling as a separate convenience layer so the generated ABI header
// contains no C++ constructs.
//
// Role names are deliberately not a closed set: a model's chat template may
// define roles beyond these, and any string may be passed through.

#pragma once

#include <WinMLTokenizer.h>

namespace WinML
{
namespace ChatRole
{

inline constexpr wchar_t System[] = WINML_CHAT_ROLE_SYSTEM;
inline constexpr wchar_t Developer[] = WINML_CHAT_ROLE_DEVELOPER;
inline constexpr wchar_t User[] = WINML_CHAT_ROLE_USER;
inline constexpr wchar_t Assistant[] = WINML_CHAT_ROLE_ASSISTANT;
inline constexpr wchar_t Tool[] = WINML_CHAT_ROLE_TOOL;

} // namespace ChatRole
} // namespace WinML
