// Copyright (C) Microsoft Corporation. All rights reserved.
//
// WinMLRuntimeRAII.h -- Optional RAII wrappers for WinML Runtime COM interfaces
//
// These types are conditionally available when the Windows Implementation
// Library (WIL) headers are already in the include path. If WIL is not
// present, including this header is safe but the WinML:: namespace will
// be empty.
//
// To enable: add the WIL NuGet package (Microsoft.Windows.ImplementationLibrary)
// to your project, or #include <wil/com.h> before this header.
//
// Example:
//   WinML::Runtime runtime = WinML::Runtime::Create();
//   WinML::Model model = runtime.LoadModelFromFile(L"model.onnx");
//   WinML::ExecutionTarget target = runtime.CreateCpuExecutionTarget();
//   WinML::PipelineBuilder builder = runtime.CreatePipelineBuilder();
//   WinML::Stage stage = builder.AddModelStage(model, target);
//   stage.RequestOutput(0);
//   WinML::Pipeline pipeline = builder.Build();
//   stage.BindInput(0, inputTensor);
//   pipeline.Run();
//   WinML::Tensor output = stage.GetOutput(0);

#pragma once

#include <WinMLRuntime.h>
#include <WinMLRuntimeOrt.h>

#include <cstddef>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#if defined(__WIL_COM_INCLUDED) || __has_include(<wil/com.h>)

#if !defined(__WIL_COM_INCLUDED)
#include <wil/com.h>
#endif

#if !defined(__WIL_RESULT_INCLUDED) && __has_include(<wil/result.h>)
#include <wil/result.h>
#endif

#if !defined(__WIL_RESOURCE) && __has_include(<wil/resource.h>)
#include <wil/resource.h>
#endif

namespace WinML
{

class Tensor;
class Stage;
class Model;
class Pipeline;
class PipelineBuilder;
class ExecutionTarget;
class TensorDataLock;

// Execution diagnostics of a stage, or null when the stage does not provide
// them. Failures other than E_NOINTERFACE are logged.
inline wil::com_ptr<IWinMLStageExecutionDiagnostics> TryGetStageExecutionDiagnostics(_In_opt_ IWinMLStage* stage) noexcept
{
    wil::com_ptr<IWinMLStageExecutionDiagnostics> diagnostics;
    if (stage)
    {
        const HRESULT hr = stage->QueryInterface(IID_PPV_ARGS(diagnostics.put()));
        if (FAILED(hr) && hr != E_NOINTERFACE)
        {
            LOG_HR(hr);
        }
    }

    return diagnostics;
}

// Weight formats of a model, or null when the model does not provide them.
// Failures other than E_NOINTERFACE are logged.
inline wil::com_ptr<IWinMLModelWeightFormats> TryGetModelWeightFormats(_In_opt_ IWinMLModel* model) noexcept
{
    wil::com_ptr<IWinMLModelWeightFormats> formats;
    if (model)
    {
        const HRESULT hr = model->QueryInterface(IID_PPV_ARGS(formats.put()));
        if (FAILED(hr) && hr != E_NOINTERFACE)
        {
            LOG_HR(hr);
        }
    }

    return formats;
}

// The values of one IWinMLStageWorkShare.
struct StageWorkShare
{
    WINML_EXECUTION_TARGET_KIND deviceKind = WINML_EXECUTION_TARGET_KIND_CPU;
    std::optional<LUID> adapterLuid;
    WINML_STAGE_WORK_IMPLEMENTATION implementation = WINML_STAGE_WORK_IMPLEMENTATION_UNKNOWN;
    UINT32 unitCount = 0;
};

// The work shares of a built stage, in the order the stage reports them.
inline std::vector<StageWorkShare> GetStageWorkShares(_In_ IWinMLStageExecutionDiagnostics* diagnostics)
{
    UINT32 count = 0;
    THROW_IF_FAILED(diagnostics->GetWorkShareCount(&count));
    std::vector<StageWorkShare> shares(count);
    for (UINT32 index = 0; index < count; index++)
    {
        wil::com_ptr<IWinMLStageWorkShare> share;
        THROW_IF_FAILED(diagnostics->GetWorkShare(index, share.put()));
        THROW_IF_FAILED(share->GetDeviceKind(&shares[index].deviceKind));
        BOOL hasLuid = FALSE;
        LUID luid = {};
        THROW_IF_FAILED(share->GetAdapterLuid(&hasLuid, &luid));
        if (hasLuid)
        {
            shares[index].adapterLuid = luid;
        }

        THROW_IF_FAILED(share->GetImplementation(&shares[index].implementation));
        THROW_IF_FAILED(share->GetUnitCount(&shares[index].unitCount));
    }

    return shares;
}

// The values of one IWinMLModelWeightFormat.
struct ModelWeightFormat
{
    WINML_WEIGHT_ENCODING encoding = WINML_WEIGHT_ENCODING_UNKNOWN;
    UINT32 bitsPerElement = 0;
    UINT32 exponentBits = 0;
    UINT32 blockSize = 0;
    UINT64 elementCount = 0;
    UINT64 byteCount = 0;
};

// The weight formats of a model, ordered by descending element count.
inline std::vector<ModelWeightFormat> GetModelWeightFormats(_In_ IWinMLModelWeightFormats* weightFormats)
{
    UINT32 count = 0;
    THROW_IF_FAILED(weightFormats->GetWeightFormatCount(&count));
    std::vector<ModelWeightFormat> formats(count);
    for (UINT32 index = 0; index < count; index++)
    {
        wil::com_ptr<IWinMLModelWeightFormat> format;
        THROW_IF_FAILED(weightFormats->GetWeightFormat(index, format.put()));
        THROW_IF_FAILED(format->GetEncoding(&formats[index].encoding));
        THROW_IF_FAILED(format->GetBitsPerElement(&formats[index].bitsPerElement));
        THROW_IF_FAILED(format->GetExponentBits(&formats[index].exponentBits));
        THROW_IF_FAILED(format->GetBlockSize(&formats[index].blockSize));
        THROW_IF_FAILED(format->GetElementCount(&formats[index].elementCount));
        THROW_IF_FAILED(format->GetByteCount(&formats[index].byteCount));
    }

    return formats;
}

// Bits per weight over all formats, 8 * bytes / elements, or std::nullopt
// when no weight formats are reported.
inline std::optional<double> GetBitsPerWeight(const std::vector<ModelWeightFormat>& formats) noexcept
{
    double elements = 0;
    double bytes = 0;
    for (const auto& format : formats)
    {
        elements += static_cast<double>(format.elementCount);
        bytes += static_cast<double>(format.byteCount);
    }

    if (elements == 0)
    {
        return std::nullopt;
    }

    return 8.0 * bytes / elements;
}

class TensorDataLock
{
  public:
    TensorDataLock() = default;
    explicit TensorDataLock(wil::com_ptr<IWinMLTensorDataLock> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    std::pair<BYTE*, UINT64> GetData() const
    {
        UINT64 size = 0;
        BYTE* data = nullptr;
        THROW_IF_FAILED(m_ptr->GetData(&data, &size));
        return {data, size};
    }

    void Commit() const
    {
        // IWinMLTensorSynchronizedDataLock is exposed only for synchronized
        // writable locks. For read-only or directly CPU-accessible locks, QI
        // returns E_NOINTERFACE and Commit() is a no-op.
        wil::com_ptr<IWinMLTensorSynchronizedDataLock> synchronizedLock;
        HRESULT hr = m_ptr->QueryInterface(IID_PPV_ARGS(synchronizedLock.put()));
        if (hr == E_NOINTERFACE)
        {
            return;
        }

        THROW_IF_FAILED(hr);
        THROW_IF_FAILED(synchronizedLock->Commit());
    }

    IWinMLTensorDataLock* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLTensorDataLock> m_ptr;
};

class Tensor
{
  public:
    Tensor() = default;
    explicit Tensor(wil::com_ptr<IWinMLTensor> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    WINML_TENSOR_DESC GetDesc() const
    {
        WINML_TENSOR_DESC param = {};
        THROW_IF_FAILED(m_ptr->GetDesc(&param));
        return param;
    }

    TensorDataLock Lock(
        WINML_TENSOR_LOCK_MODE mode,
        WINML_TENSOR_LOCK_FLAGS flags = WINML_TENSOR_LOCK_FLAG_NONE) const
    {
        wil::com_ptr<IWinMLTensorDataLock> dataLock;
        THROW_IF_FAILED(m_ptr->Lock(mode, flags, dataLock.put()));
        return TensorDataLock(std::move(dataLock));
    }

    IWinMLTensor* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLTensor> m_ptr;
};

class Stage
{
  public:
    Stage() = default;
    explicit Stage(wil::com_ptr<IWinMLStage> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    void BindInput(UINT32 index, const Tensor& tensor)
    {
        THROW_IF_FAILED(m_ptr->BindInput(index, tensor.get()));
    }

    void BindOutput(UINT32 index, const Tensor& tensor)
    {
        THROW_IF_FAILED(m_ptr->BindOutput(index, tensor.get()));
    }

    void RequestOutput(UINT32 index)
    {
        THROW_IF_FAILED(m_ptr->RequestOutput(index));
    }

    void ResetOutput(UINT32 index)
    {
        THROW_IF_FAILED(m_ptr->ResetOutput(index));
    }

    Tensor GetOutput(UINT32 index) const
    {
        wil::com_ptr<IWinMLTensor> tensor;
        THROW_IF_FAILED(m_ptr->GetOutput(index, tensor.put()));
        return Tensor(std::move(tensor));
    }

    void SetOrtProviderOption(
        PCWSTR key,
        PCWSTR value)
    {
        wil::com_ptr<IWinMLOrtStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->SetProviderOption(key, value));
    }

    void SetOrtSessionConfigEntry(PCWSTR key, PCWSTR value)
    {
        wil::com_ptr<IWinMLOrtStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->SetSessionConfigEntry(key, value));
    }

    void SetOrtSharedContextGroup(PCWSTR groupName)
    {
        wil::com_ptr<IWinMLOrtStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->SetSharedContextGroup(groupName));
    }

    void ClearOrtSharedContextGroup()
    {
        wil::com_ptr<IWinMLOrtStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->ClearSharedContextGroup());
    }

    UINT32 GetInputCount() const
    {
        wil::com_ptr<IWinMLStageSchema> schema;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(schema.put())));

        UINT32 count = 0;
        THROW_IF_FAILED(schema->GetInputCount(&count));
        return count;
    }

    UINT32 GetOutputCount() const
    {
        wil::com_ptr<IWinMLStageSchema> schema;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(schema.put())));

        UINT32 count = 0;
        THROW_IF_FAILED(schema->GetOutputCount(&count));
        return count;
    }

    void RewindTo(UINT64 position)
    {
        wil::com_ptr<IWinMLStatefulStage> stateful;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(stateful.put())));
        THROW_IF_FAILED(stateful->RewindTo(position));
    }

    UINT64 GetSequencePosition() const
    {
        wil::com_ptr<IWinMLStatefulStage> stateful;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(stateful.put())));

        UINT64 position = 0;
        THROW_IF_FAILED(stateful->GetSequencePosition(&position));
        return position;
    }

    UINT64 GetSequenceCapacity() const
    {
        wil::com_ptr<IWinMLStatefulStage> stateful;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(stateful.put())));

        UINT64 capacity = 0;
        THROW_IF_FAILED(stateful->GetSequenceCapacity(&capacity));
        return capacity;
    }

    void SetSequenceCapacity(UINT64 capacity)
    {
        wil::com_ptr<IWinMLStatefulStage> stateful;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(stateful.put())));
        THROW_IF_FAILED(stateful->SetSequenceCapacity(capacity));
    }

    // The capacity the artifact declares, which the backend deliberately does
    // not adopt verbatim as the effective window. std::nullopt means the stage
    // reports no declared value, never a zero-token window.
    std::optional<UINT64> GetDeclaredSequenceCapacity() const
    {
        wil::com_ptr<IWinMLStatefulStage> stateful;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(stateful.put())));

        WINML_SEQUENCE_CAPACITY_DISCLOSURE disclosure =
            WINML_SEQUENCE_CAPACITY_DISCLOSURE_UNKNOWN;
        UINT64 capacity = 0;
        THROW_IF_FAILED(stateful->GetDeclaredSequenceCapacity(
            &disclosure,
            &capacity));
        if (disclosure != WINML_SEQUENCE_CAPACITY_DISCLOSURE_ARTIFACT_DECLARED)
        {
            return std::nullopt;
        }

        return capacity;
    }

    void SetCallerOwnsStateTensors(bool value)
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->SetCallerOwnsStateTensors(value ? TRUE : FALSE));
    }

    void SetSequenceCapacityHint(UINT64 capacity)
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->SetSequenceCapacityHint(capacity));
    }

    UINT64 GetSequenceCapacityHint() const
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));

        UINT64 capacity = 0;
        THROW_IF_FAILED(options->GetSequenceCapacityHint(&capacity));
        return capacity;
    }

    void ClearSequenceCapacityHint()
    {
        SetSequenceCapacityHint(0);
    }

    bool GetCallerOwnsStateTensors() const
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));

        BOOL value = FALSE;
        THROW_IF_FAILED(options->GetCallerOwnsStateTensors(&value));
        return value != FALSE;
    }

    void AddStateTensorPair(UINT32 inputIndex, UINT32 outputIndex)
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->AddStateTensorPair(inputIndex, outputIndex));
    }

    void ClearStateTensorPairs()
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));
        THROW_IF_FAILED(options->ClearStateTensorPairs());
    }

    std::vector<std::pair<UINT32, UINT32>> GetStateTensorPairs() const
    {
        wil::com_ptr<IWinMLStatefulStageOptions> options;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(options.put())));

        UINT32 count = 0;
        THROW_IF_FAILED(options->GetStateTensorPairCount(&count));
        std::vector<std::pair<UINT32, UINT32>> pairs(count);
        for (UINT32 index = 0; index < count; ++index)
        {
            THROW_IF_FAILED(options->GetStateTensorPair(
                index,
                &pairs[index].first,
                &pairs[index].second));
        }
        return pairs;
    }

    std::wstring GetDebugName() const
    {
        LPCWSTR debugName = nullptr;
        THROW_IF_FAILED(m_ptr->GetDebugName(&debugName));
        return std::wstring(debugName);
    }

    void SetExecutionDiagnosticsEnabled(bool enabled)
    {
        wil::com_ptr<IWinMLStageExecutionDiagnostics> diagnostics;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(diagnostics.put())));
        THROW_IF_FAILED(diagnostics->SetExecutionDiagnosticsEnabled(enabled ? TRUE : FALSE));
    }

    bool GetExecutionDiagnosticsEnabled() const
    {
        wil::com_ptr<IWinMLStageExecutionDiagnostics> diagnostics;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(diagnostics.put())));

        BOOL enabled = FALSE;
        THROW_IF_FAILED(diagnostics->GetExecutionDiagnosticsEnabled(&enabled));
        return enabled != FALSE;
    }

    WINML_STAGE_PLACEMENT_COVERAGE GetPlacementCoverage() const
    {
        wil::com_ptr<IWinMLStageExecutionDiagnostics> diagnostics;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(diagnostics.put())));

        WINML_STAGE_PLACEMENT_COVERAGE coverage = WINML_STAGE_PLACEMENT_COVERAGE_UNKNOWN;
        THROW_IF_FAILED(diagnostics->GetPlacementCoverage(&coverage));
        return coverage;
    }

    std::vector<StageWorkShare> GetWorkShares() const
    {
        wil::com_ptr<IWinMLStageExecutionDiagnostics> diagnostics;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(diagnostics.put())));
        return GetStageWorkShares(diagnostics.get());
    }

    IWinMLStage* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLStage> m_ptr;
};

class Model
{
  public:
    Model() = default;
    explicit Model(wil::com_ptr<IWinMLModel> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    UINT32 GetInputCount() const
    {
        wil::com_ptr<IWinMLModelSchema> schema;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(schema.put())));

        UINT32 count = 0;
        THROW_IF_FAILED(schema->GetInputCount(&count));
        return count;
    }

    UINT32 GetOutputCount() const
    {
        wil::com_ptr<IWinMLModelSchema> schema;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(schema.put())));

        UINT32 count = 0;
        THROW_IF_FAILED(schema->GetOutputCount(&count));
        return count;
    }

    std::vector<ModelWeightFormat> GetWeightFormats() const
    {
        wil::com_ptr<IWinMLModelWeightFormats> formats;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(formats.put())));
        return GetModelWeightFormats(formats.get());
    }

    std::optional<double> GetBitsPerWeight() const
    {
        return WinML::GetBitsPerWeight(GetWeightFormats());
    }

    IWinMLModel* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLModel> m_ptr;
};

class Pipeline
{
  public:
    Pipeline() = default;
    explicit Pipeline(wil::com_ptr<IWinMLPipeline> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    void Run()
    {
        THROW_IF_FAILED(m_ptr->Run());
    }

    void Reset()
    {
        THROW_IF_FAILED(m_ptr->ResetExecutionState());
    }

    IWinMLPipeline* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLPipeline> m_ptr;
};

class ExecutionTarget
{
  public:
    ExecutionTarget() = default;
    explicit ExecutionTarget(wil::com_ptr<IWinMLExecutionTarget> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    WINML_EXECUTION_TARGET_KIND GetKind() const
    {
        WINML_EXECUTION_TARGET_KIND kind = {};
        THROW_IF_FAILED(m_ptr->GetKind(&kind));
        return kind;
    }

    Tensor CreateTensor(const WINML_TENSOR_DESC& desc, const void* data = nullptr, size_t dataSize = 0) const
    {
        wil::com_ptr<IWinMLRawTensorFactory> factory;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(factory.put())));

        wil::com_ptr<IWinMLTensor> tensor;
        THROW_IF_FAILED(factory->CreateTensor(&desc, data, static_cast<UINT64>(dataSize), tensor.put()));
        return Tensor(std::move(tensor));
    }

    Tensor CreateTensorFromBuffer(const WINML_TENSOR_DESC& desc, const WINML_BUFFER_BINDING& binding) const
    {
        wil::com_ptr<IWinMLRawTensorFactory> factory;
        THROW_IF_FAILED(m_ptr->QueryInterface(IID_PPV_ARGS(factory.put())));

        wil::com_ptr<IWinMLTensor> tensor;
        THROW_IF_FAILED(factory->CreateTensorFromBuffer(&desc, &binding, tensor.put()));
        return Tensor(std::move(tensor));
    }

    IWinMLExecutionTarget* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLExecutionTarget> m_ptr;
};

class PipelineBuilder
{
  public:
    PipelineBuilder() = default;
    explicit PipelineBuilder(wil::com_ptr<IWinMLPipelineBuilder> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    Stage AddModelStage(
        const Model& model,
        const ExecutionTarget& target,
        PCWSTR debugName = nullptr)
    {
        wil::com_ptr<IWinMLStage> stage;
        THROW_IF_FAILED(m_ptr->AddModelStage(model.get(), target.get(), debugName, stage.put()));
        return Stage(std::move(stage));
    }

    void Connect(const Stage& from, UINT32 sourceOutputIndex, const Stage& to, UINT32 targetInputIndex)
    {
        THROW_IF_FAILED(m_ptr->Connect(from.get(), sourceOutputIndex, to.get(), targetInputIndex));
    }

    void ConnectNextIteration(const Stage& from, UINT32 sourceOutputIndex, const Stage& to, UINT32 targetInputIndex)
    {
        THROW_IF_FAILED(m_ptr->ConnectNextIteration(from.get(), sourceOutputIndex, to.get(), targetInputIndex));
    }

    Pipeline Build()
    {
        wil::com_ptr<IWinMLPipeline> pipeline;
        THROW_IF_FAILED(m_ptr->Build(pipeline.put()));
        return Pipeline(std::move(pipeline));
    }

    IWinMLPipelineBuilder* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLPipelineBuilder> m_ptr;
};

class Runtime
{
  public:
    Runtime() = default;
    explicit Runtime(wil::com_ptr<IWinMLRuntime> ptr)
        : m_ptr(std::move(ptr))
    {
    }

    static Runtime Create()
    {
        wil::com_ptr<IWinMLRuntime> rt;
        THROW_IF_FAILED(WinMLCreateRuntime(IID_IWinMLRuntime, reinterpret_cast<void**>(rt.put())));
        return Runtime(std::move(rt));
    }

    Model LoadModelFromFile(PCWSTR path) const
    {
        wil::com_ptr<IWinMLModel> model;
        THROW_IF_FAILED(m_ptr->LoadModelFromFile(path, nullptr, model.put()));
        return Model(std::move(model));
    }

    // A model file, or a model directory for the model-backed Task entry points.
    Model LoadModelFromPath(PCWSTR path) const
    {
        wil::com_ptr<IWinMLModel> model;
        THROW_IF_FAILED(m_ptr->LoadModelFromPath(path, nullptr, model.put()));
        return Model(std::move(model));
    }

    PipelineBuilder CreatePipelineBuilder() const
    {
        wil::com_ptr<IWinMLPipelineBuilder> builder;
        THROW_IF_FAILED(m_ptr->CreatePipelineBuilder(builder.put()));
        return PipelineBuilder(std::move(builder));
    }

    ExecutionTarget CreateCpuExecutionTarget() const
    {
        wil::com_ptr<IWinMLExecutionTarget> target;
        THROW_IF_FAILED(m_ptr->CreateCpuExecutionTarget(target.put()));
        return ExecutionTarget(std::move(target));
    }

    ExecutionTarget CreateExecutionTarget(
        WINML_EXECUTION_TARGET_KIND kind,
        WINML_EXECUTION_TARGET_PREFERENCE preference =
            WINML_EXECUTION_TARGET_PREFERENCE_DEFAULT) const
    {
        wil::com_ptr<IWinMLExecutionTarget> target;
        THROW_IF_FAILED(m_ptr->CreateExecutionTarget(kind, preference, target.put()));
        return ExecutionTarget(std::move(target));
    }

    ExecutionTarget CreateExecutionTargetFromD3D12(
        IUnknown* d3d12Device,
        IUnknown* d3d12CommandQueue = nullptr) const
    {
        wil::com_ptr<IWinMLExecutionTarget> target;
        THROW_IF_FAILED(
            m_ptr->CreateExecutionTargetFromD3D12(d3d12Device, d3d12CommandQueue, target.put()));
        return ExecutionTarget(std::move(target));
    }

    ExecutionTarget CreateExecutionTargetFromAdapter(IUnknown* dxCoreAdapter) const
    {
        wil::com_ptr<IWinMLExecutionTarget> target;
        THROW_IF_FAILED(m_ptr->CreateExecutionTargetFromAdapter(dxCoreAdapter, target.put()));
        return ExecutionTarget(std::move(target));
    }

    IWinMLRuntime* get() const
    {
        return m_ptr.get();
    }

    explicit operator bool() const
    {
        return m_ptr != nullptr;
    }

  private:
    wil::com_ptr<IWinMLRuntime> m_ptr;
};

} // namespace WinML

#endif // __WIL_COM_INCLUDED || __has_include(<wil/com.h>)
