// Copyright (C) Microsoft Corporation. All rights reserved.
//
// winml/tensors/WinMLTensors.h - Convenience "include everything" header.
//
// Pulls in every per-vertical tensorization adapter header. Including this
// header transitively pulls WIC, Media Foundation, and other Win32
// headers - intentionally heavy.
//
// PREFER per-vertical includes for production code:
//
//     #include <winml/tensors/WinMLTensorCommon.h>      // shared types
//     #include <winml/tensors/WinMLTensorWIC.h>         // only what you use
//
// Use this umbrella header only in sample / scratch code where a single
// include is more convenient than picking specific verticals.

#pragma once

#include <winml/tensors/WinMLTensorCommon.h>

#include <winml/tensors/WinMLTensorRaw.h>
#include <winml/tensors/WinMLTensorWIC.h>
#include <winml/tensors/WinMLTensorGDI.h>
#include <winml/tensors/WinMLTensorMediaFoundation.h>
#include <winml/tensors/WinMLTensorText.h>
