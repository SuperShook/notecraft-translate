// Copyright (C) Microsoft Corporation. All rights reserved.

#pragma once

#include <windows.h>

#include <WinMLConversation.h>
#include <WinMLTasksRuntime.h>
#include <WinMLTextGenerationTask.h>
#include <WinMLChatCompletionTask.h>
#include <WinMLAutomaticSpeechRecognitionTask.h>

// Creates the Task runtime over an existing Runtime. The input has exactly one
// correct type, so it is typed: passing anything else is a compile error rather
// than a failed QueryInterface at run time. The output stays REFIID plus void**
// because the caller chooses which Task interface it wants.
STDAPI WinMLCreateTasks(
    _In_ IWinMLRuntime* runtime,
    _In_ REFIID interfaceId,
    _COM_Outptr_ void** tasks);
