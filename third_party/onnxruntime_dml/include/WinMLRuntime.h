

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLRuntime.idl:
    Oicf, W1, Zp8, env=Win64 (32b run), target_arch=AMD64 8.01.0628 
    protocol : all , ms_ext, c_ext, robust
    error checks: allocation ref bounds_check enum stub_data 
    VC __declspec() decoration level: 
         __declspec(uuid()), __declspec(selectany), __declspec(novtable)
         DECLSPEC_UUID(), MIDL_INTERFACE()
*/
/* @@MIDL_FILE_HEADING(  ) */



/* verify that the <rpcndr.h> version is high enough to compile this file*/
#ifndef __REQUIRED_RPCNDR_H_VERSION__
#define __REQUIRED_RPCNDR_H_VERSION__ 500
#endif

#include "rpc.h"
#include "rpcndr.h"

#ifndef __RPCNDR_H_VERSION__
#error this stub requires an updated version of <rpcndr.h>
#endif /* __RPCNDR_H_VERSION__ */

#ifndef COM_NO_WINDOWS_H
#include "windows.h"
#include "ole2.h"
#endif /*COM_NO_WINDOWS_H*/

#ifndef __WinMLRuntime_h__
#define __WinMLRuntime_h__

#if defined(_MSC_VER) && (_MSC_VER >= 1020)
#pragma once
#endif

#ifndef DECLSPEC_XFGVIRT
#if defined(_CONTROL_FLOW_GUARD_XFG)
#define DECLSPEC_XFGVIRT(base, func) __declspec(xfg_virtual(base, func))
#else
#define DECLSPEC_XFGVIRT(base, func)
#endif
#endif

/* Forward Declarations */ 

#ifndef __IWinMLRuntime_FWD_DEFINED__
#define __IWinMLRuntime_FWD_DEFINED__
typedef interface IWinMLRuntime IWinMLRuntime;

#endif 	/* __IWinMLRuntime_FWD_DEFINED__ */


#ifndef __IWinMLModel_FWD_DEFINED__
#define __IWinMLModel_FWD_DEFINED__
typedef interface IWinMLModel IWinMLModel;

#endif 	/* __IWinMLModel_FWD_DEFINED__ */


#ifndef __IWinMLModelSchema_FWD_DEFINED__
#define __IWinMLModelSchema_FWD_DEFINED__
typedef interface IWinMLModelSchema IWinMLModelSchema;

#endif 	/* __IWinMLModelSchema_FWD_DEFINED__ */


#ifndef __IWinMLModelWeightFormat_FWD_DEFINED__
#define __IWinMLModelWeightFormat_FWD_DEFINED__
typedef interface IWinMLModelWeightFormat IWinMLModelWeightFormat;

#endif 	/* __IWinMLModelWeightFormat_FWD_DEFINED__ */


#ifndef __IWinMLModelWeightFormats_FWD_DEFINED__
#define __IWinMLModelWeightFormats_FWD_DEFINED__
typedef interface IWinMLModelWeightFormats IWinMLModelWeightFormats;

#endif 	/* __IWinMLModelWeightFormats_FWD_DEFINED__ */


#ifndef __IWinMLPipelineBuilder_FWD_DEFINED__
#define __IWinMLPipelineBuilder_FWD_DEFINED__
typedef interface IWinMLPipelineBuilder IWinMLPipelineBuilder;

#endif 	/* __IWinMLPipelineBuilder_FWD_DEFINED__ */


#ifndef __IWinMLStage_FWD_DEFINED__
#define __IWinMLStage_FWD_DEFINED__
typedef interface IWinMLStage IWinMLStage;

#endif 	/* __IWinMLStage_FWD_DEFINED__ */


#ifndef __IWinMLStageHostBuffers_FWD_DEFINED__
#define __IWinMLStageHostBuffers_FWD_DEFINED__
typedef interface IWinMLStageHostBuffers IWinMLStageHostBuffers;

#endif 	/* __IWinMLStageHostBuffers_FWD_DEFINED__ */


#ifndef __IWinMLStageSchema_FWD_DEFINED__
#define __IWinMLStageSchema_FWD_DEFINED__
typedef interface IWinMLStageSchema IWinMLStageSchema;

#endif 	/* __IWinMLStageSchema_FWD_DEFINED__ */


#ifndef __IWinMLStageWorkShare_FWD_DEFINED__
#define __IWinMLStageWorkShare_FWD_DEFINED__
typedef interface IWinMLStageWorkShare IWinMLStageWorkShare;

#endif 	/* __IWinMLStageWorkShare_FWD_DEFINED__ */


#ifndef __IWinMLStageExecutionDiagnostics_FWD_DEFINED__
#define __IWinMLStageExecutionDiagnostics_FWD_DEFINED__
typedef interface IWinMLStageExecutionDiagnostics IWinMLStageExecutionDiagnostics;

#endif 	/* __IWinMLStageExecutionDiagnostics_FWD_DEFINED__ */


#ifndef __IWinMLStatefulStage_FWD_DEFINED__
#define __IWinMLStatefulStage_FWD_DEFINED__
typedef interface IWinMLStatefulStage IWinMLStatefulStage;

#endif 	/* __IWinMLStatefulStage_FWD_DEFINED__ */


#ifndef __IWinMLStatefulStageOptions_FWD_DEFINED__
#define __IWinMLStatefulStageOptions_FWD_DEFINED__
typedef interface IWinMLStatefulStageOptions IWinMLStatefulStageOptions;

#endif 	/* __IWinMLStatefulStageOptions_FWD_DEFINED__ */


#ifndef __IWinMLCallerBoundStageOptions_FWD_DEFINED__
#define __IWinMLCallerBoundStageOptions_FWD_DEFINED__
typedef interface IWinMLCallerBoundStageOptions IWinMLCallerBoundStageOptions;

#endif 	/* __IWinMLCallerBoundStageOptions_FWD_DEFINED__ */


#ifndef __IWinMLPipeline_FWD_DEFINED__
#define __IWinMLPipeline_FWD_DEFINED__
typedef interface IWinMLPipeline IWinMLPipeline;

#endif 	/* __IWinMLPipeline_FWD_DEFINED__ */


#ifndef __IWinMLPipelineExecution_FWD_DEFINED__
#define __IWinMLPipelineExecution_FWD_DEFINED__
typedef interface IWinMLPipelineExecution IWinMLPipelineExecution;

#endif 	/* __IWinMLPipelineExecution_FWD_DEFINED__ */


#ifndef __IWinMLPipelineIterationExecution_FWD_DEFINED__
#define __IWinMLPipelineIterationExecution_FWD_DEFINED__
typedef interface IWinMLPipelineIterationExecution IWinMLPipelineIterationExecution;

#endif 	/* __IWinMLPipelineIterationExecution_FWD_DEFINED__ */


#ifndef __IWinMLFence_FWD_DEFINED__
#define __IWinMLFence_FWD_DEFINED__
typedef interface IWinMLFence IWinMLFence;

#endif 	/* __IWinMLFence_FWD_DEFINED__ */


#ifndef __IWinMLExecutionTarget_FWD_DEFINED__
#define __IWinMLExecutionTarget_FWD_DEFINED__
typedef interface IWinMLExecutionTarget IWinMLExecutionTarget;

#endif 	/* __IWinMLExecutionTarget_FWD_DEFINED__ */


#ifndef __IWinMLD3D12ExecutionTarget_FWD_DEFINED__
#define __IWinMLD3D12ExecutionTarget_FWD_DEFINED__
typedef interface IWinMLD3D12ExecutionTarget IWinMLD3D12ExecutionTarget;

#endif 	/* __IWinMLD3D12ExecutionTarget_FWD_DEFINED__ */


#ifndef __IWinMLModelCompileOptions_FWD_DEFINED__
#define __IWinMLModelCompileOptions_FWD_DEFINED__
typedef interface IWinMLModelCompileOptions IWinMLModelCompileOptions;

#endif 	/* __IWinMLModelCompileOptions_FWD_DEFINED__ */


#ifndef __IWinMLOnnxSymbolicDimensionOverrides_FWD_DEFINED__
#define __IWinMLOnnxSymbolicDimensionOverrides_FWD_DEFINED__
typedef interface IWinMLOnnxSymbolicDimensionOverrides IWinMLOnnxSymbolicDimensionOverrides;

#endif 	/* __IWinMLOnnxSymbolicDimensionOverrides_FWD_DEFINED__ */


#ifndef __IWinMLModelCompiler_FWD_DEFINED__
#define __IWinMLModelCompiler_FWD_DEFINED__
typedef interface IWinMLModelCompiler IWinMLModelCompiler;

#endif 	/* __IWinMLModelCompiler_FWD_DEFINED__ */


#ifndef __IWinMLResourceMapReader_FWD_DEFINED__
#define __IWinMLResourceMapReader_FWD_DEFINED__
typedef interface IWinMLResourceMapReader IWinMLResourceMapReader;

#endif 	/* __IWinMLResourceMapReader_FWD_DEFINED__ */


#ifndef __IWinMLStreamingResourceMapReader_FWD_DEFINED__
#define __IWinMLStreamingResourceMapReader_FWD_DEFINED__
typedef interface IWinMLStreamingResourceMapReader IWinMLStreamingResourceMapReader;

#endif 	/* __IWinMLStreamingResourceMapReader_FWD_DEFINED__ */


#ifndef __IWinMLCompileOutputSink_FWD_DEFINED__
#define __IWinMLCompileOutputSink_FWD_DEFINED__
typedef interface IWinMLCompileOutputSink IWinMLCompileOutputSink;

#endif 	/* __IWinMLCompileOutputSink_FWD_DEFINED__ */


#ifndef __IWinMLProcessor_FWD_DEFINED__
#define __IWinMLProcessor_FWD_DEFINED__
typedef interface IWinMLProcessor IWinMLProcessor;

#endif 	/* __IWinMLProcessor_FWD_DEFINED__ */


#ifndef __IWinMLD3D12Processor_FWD_DEFINED__
#define __IWinMLD3D12Processor_FWD_DEFINED__
typedef interface IWinMLD3D12Processor IWinMLD3D12Processor;

#endif 	/* __IWinMLD3D12Processor_FWD_DEFINED__ */


#ifndef __IWinMLTensorProcessorFactory_FWD_DEFINED__
#define __IWinMLTensorProcessorFactory_FWD_DEFINED__
typedef interface IWinMLTensorProcessorFactory IWinMLTensorProcessorFactory;

#endif 	/* __IWinMLTensorProcessorFactory_FWD_DEFINED__ */


#ifndef __IWinMLSequenceSegmentLayout_FWD_DEFINED__
#define __IWinMLSequenceSegmentLayout_FWD_DEFINED__
typedef interface IWinMLSequenceSegmentLayout IWinMLSequenceSegmentLayout;

#endif 	/* __IWinMLSequenceSegmentLayout_FWD_DEFINED__ */


#ifndef __IWinMLMediaEncoder_FWD_DEFINED__
#define __IWinMLMediaEncoder_FWD_DEFINED__
typedef interface IWinMLMediaEncoder IWinMLMediaEncoder;

#endif 	/* __IWinMLMediaEncoder_FWD_DEFINED__ */


#ifndef __IWinMLSegmentedSequenceStage_FWD_DEFINED__
#define __IWinMLSegmentedSequenceStage_FWD_DEFINED__
typedef interface IWinMLSegmentedSequenceStage IWinMLSegmentedSequenceStage;

#endif 	/* __IWinMLSegmentedSequenceStage_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "oaidl.h"
#include "WinMLTensor.h"
#include "WinMLTensorFactory.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLRuntime_0000_0000 */
/* [local] */ 

typedef 
enum WINML_EXECUTION_TARGET_KIND
    {
        WINML_EXECUTION_TARGET_KIND_CPU	= 1,
        WINML_EXECUTION_TARGET_KIND_GPU	= 2,
        WINML_EXECUTION_TARGET_KIND_NPU	= 3
    } 	WINML_EXECUTION_TARGET_KIND;

typedef 
enum WINML_EXECUTION_TARGET_PREFERENCE
    {
        WINML_EXECUTION_TARGET_PREFERENCE_DEFAULT	= 0,
        WINML_EXECUTION_TARGET_PREFERENCE_PERFORMANCE	= 1,
        WINML_EXECUTION_TARGET_PREFERENCE_EFFICIENCY	= 2
    } 	WINML_EXECUTION_TARGET_PREFERENCE;

typedef 
enum WINML_PIPELINE_EXECUTION_CAPABILITIES
    {
        WINML_PIPELINE_EXECUTION_CAPABILITY_NONE	= 0,
        WINML_PIPELINE_EXECUTION_CAPABILITY_REPLAYABLE	= 0x1,
        WINML_PIPELINE_EXECUTION_CAPABILITY_ITERATIVE_REPLAY	= 0x2
    } 	WINML_PIPELINE_EXECUTION_CAPABILITIES;

DEFINE_ENUM_FLAG_OPERATORS(WINML_PIPELINE_EXECUTION_CAPABILITIES);
#ifdef __midl
#ifndef LUID_DEFINED
#define LUID_DEFINED
typedef struct __LUID
    {
    DWORD LowPart;
    LONG HighPart;
    } 	LUID;

typedef struct __LUID *PLUID;

#endif
#endif
typedef struct WINML_TENSOR_SCHEMA_DESC
    {
    WINML_TENSOR_DATA_TYPE dataType;
    UINT32 dimensionCount;
    /* [size_is] */ const UINT64 *dimensions;
    } 	WINML_TENSOR_SCHEMA_DESC;

typedef 
enum WINML_COMPILED_MODEL_FORM
    {
        WINML_COMPILED_MODEL_FORM_DEVICE_TARGETED	= 0,
        WINML_COMPILED_MODEL_FORM_DURABLE	= 1
    } 	WINML_COMPILED_MODEL_FORM;

typedef struct WINML_RESOURCE_DESCRIPTOR
    {
    UINT64 byteSize;
    UINT64 alignment;
    UINT64 offset;
    } 	WINML_RESOURCE_DESCRIPTOR;

typedef 
enum WINML_SEQUENCE_CAPACITY_DISCLOSURE
    {
        WINML_SEQUENCE_CAPACITY_DISCLOSURE_UNKNOWN	= 0,
        WINML_SEQUENCE_CAPACITY_DISCLOSURE_ARTIFACT_DECLARED	= 1
    } 	WINML_SEQUENCE_CAPACITY_DISCLOSURE;

































extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLRuntime_INTERFACE_DEFINED__
#define __IWinMLRuntime_INTERFACE_DEFINED__

/* interface IWinMLRuntime */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLRuntime;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("6954707d-3987-491a-ada9-2bea9b0e13f9")
    IWinMLRuntime : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE LoadModelFromFile( 
            /* [string][in] */ LPCWSTR path,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE LoadModelFromBuffer( 
            /* [size_is][in] */ const BYTE *bytes,
            /* [in] */ UINT64 byteCount,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreatePipelineBuilder( 
            /* [retval][out] */ IWinMLPipelineBuilder **builder) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateCpuExecutionTarget( 
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateExecutionTargetFromAdapter( 
            /* [in] */ IUnknown *dxCoreAdapter,
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateExecutionTargetFromD3D12( 
            /* [in] */ IUnknown *d3d12Device,
            /* [unique][in] */ IUnknown *d3d12CommandQueue,
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateExecutionTarget( 
            /* [in] */ WINML_EXECUTION_TARGET_KIND kind,
            /* [in] */ WINML_EXECUTION_TARGET_PREFERENCE preference,
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE LoadModelFromPath( 
            /* [string][in] */ LPCWSTR path,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLRuntimeVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLRuntime * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLRuntime * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLRuntime * This);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, LoadModelFromFile)
        HRESULT ( STDMETHODCALLTYPE *LoadModelFromFile )( 
            IWinMLRuntime * This,
            /* [string][in] */ LPCWSTR path,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, LoadModelFromBuffer)
        HRESULT ( STDMETHODCALLTYPE *LoadModelFromBuffer )( 
            IWinMLRuntime * This,
            /* [size_is][in] */ const BYTE *bytes,
            /* [in] */ UINT64 byteCount,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, CreatePipelineBuilder)
        HRESULT ( STDMETHODCALLTYPE *CreatePipelineBuilder )( 
            IWinMLRuntime * This,
            /* [retval][out] */ IWinMLPipelineBuilder **builder);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, CreateCpuExecutionTarget)
        HRESULT ( STDMETHODCALLTYPE *CreateCpuExecutionTarget )( 
            IWinMLRuntime * This,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, CreateExecutionTargetFromAdapter)
        HRESULT ( STDMETHODCALLTYPE *CreateExecutionTargetFromAdapter )( 
            IWinMLRuntime * This,
            /* [in] */ IUnknown *dxCoreAdapter,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, CreateExecutionTargetFromD3D12)
        HRESULT ( STDMETHODCALLTYPE *CreateExecutionTargetFromD3D12 )( 
            IWinMLRuntime * This,
            /* [in] */ IUnknown *d3d12Device,
            /* [unique][in] */ IUnknown *d3d12CommandQueue,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, CreateExecutionTarget)
        HRESULT ( STDMETHODCALLTYPE *CreateExecutionTarget )( 
            IWinMLRuntime * This,
            /* [in] */ WINML_EXECUTION_TARGET_KIND kind,
            /* [in] */ WINML_EXECUTION_TARGET_PREFERENCE preference,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        DECLSPEC_XFGVIRT(IWinMLRuntime, LoadModelFromPath)
        HRESULT ( STDMETHODCALLTYPE *LoadModelFromPath )( 
            IWinMLRuntime * This,
            /* [string][in] */ LPCWSTR path,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model);
        
        END_INTERFACE
    } IWinMLRuntimeVtbl;

    interface IWinMLRuntime
    {
        CONST_VTBL struct IWinMLRuntimeVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLRuntime_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLRuntime_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLRuntime_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLRuntime_LoadModelFromFile(This,path,resources,model)	\
    ( (This)->lpVtbl -> LoadModelFromFile(This,path,resources,model) ) 

#define IWinMLRuntime_LoadModelFromBuffer(This,bytes,byteCount,resources,model)	\
    ( (This)->lpVtbl -> LoadModelFromBuffer(This,bytes,byteCount,resources,model) ) 

#define IWinMLRuntime_CreatePipelineBuilder(This,builder)	\
    ( (This)->lpVtbl -> CreatePipelineBuilder(This,builder) ) 

#define IWinMLRuntime_CreateCpuExecutionTarget(This,target)	\
    ( (This)->lpVtbl -> CreateCpuExecutionTarget(This,target) ) 

#define IWinMLRuntime_CreateExecutionTargetFromAdapter(This,dxCoreAdapter,target)	\
    ( (This)->lpVtbl -> CreateExecutionTargetFromAdapter(This,dxCoreAdapter,target) ) 

#define IWinMLRuntime_CreateExecutionTargetFromD3D12(This,d3d12Device,d3d12CommandQueue,target)	\
    ( (This)->lpVtbl -> CreateExecutionTargetFromD3D12(This,d3d12Device,d3d12CommandQueue,target) ) 

#define IWinMLRuntime_CreateExecutionTarget(This,kind,preference,target)	\
    ( (This)->lpVtbl -> CreateExecutionTarget(This,kind,preference,target) ) 

#define IWinMLRuntime_LoadModelFromPath(This,path,resources,model)	\
    ( (This)->lpVtbl -> LoadModelFromPath(This,path,resources,model) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLRuntime_INTERFACE_DEFINED__ */


#ifndef __IWinMLModel_INTERFACE_DEFINED__
#define __IWinMLModel_INTERFACE_DEFINED__

/* interface IWinMLModel */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModel;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("2453f1b4-81ce-4fd4-99ce-b83136883ff4")
    IWinMLModel : public IUnknown
    {
    public:
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModel * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModel * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModel * This);
        
        END_INTERFACE
    } IWinMLModelVtbl;

    interface IWinMLModel
    {
        CONST_VTBL struct IWinMLModelVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModel_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModel_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModel_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModel_INTERFACE_DEFINED__ */


#ifndef __IWinMLModelSchema_INTERFACE_DEFINED__
#define __IWinMLModelSchema_INTERFACE_DEFINED__

/* interface IWinMLModelSchema */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelSchema;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("7696a11b-6f39-478a-b33d-c69850dbc2dc")
    IWinMLModelSchema : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetInputCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetInputTensorDesc( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_SCHEMA_DESC *desc) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputTensorDesc( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_SCHEMA_DESC *desc) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelSchemaVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelSchema * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelSchema * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelSchema * This);
        
        DECLSPEC_XFGVIRT(IWinMLModelSchema, GetInputCount)
        HRESULT ( STDMETHODCALLTYPE *GetInputCount )( 
            IWinMLModelSchema * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLModelSchema, GetInputTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetInputTensorDesc )( 
            IWinMLModelSchema * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_SCHEMA_DESC *desc);
        
        DECLSPEC_XFGVIRT(IWinMLModelSchema, GetOutputCount)
        HRESULT ( STDMETHODCALLTYPE *GetOutputCount )( 
            IWinMLModelSchema * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLModelSchema, GetOutputTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetOutputTensorDesc )( 
            IWinMLModelSchema * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_SCHEMA_DESC *desc);
        
        END_INTERFACE
    } IWinMLModelSchemaVtbl;

    interface IWinMLModelSchema
    {
        CONST_VTBL struct IWinMLModelSchemaVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelSchema_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelSchema_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelSchema_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelSchema_GetInputCount(This,count)	\
    ( (This)->lpVtbl -> GetInputCount(This,count) ) 

#define IWinMLModelSchema_GetInputTensorDesc(This,index,desc)	\
    ( (This)->lpVtbl -> GetInputTensorDesc(This,index,desc) ) 

#define IWinMLModelSchema_GetOutputCount(This,count)	\
    ( (This)->lpVtbl -> GetOutputCount(This,count) ) 

#define IWinMLModelSchema_GetOutputTensorDesc(This,index,desc)	\
    ( (This)->lpVtbl -> GetOutputTensorDesc(This,index,desc) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelSchema_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0003 */
/* [local] */ 

typedef 
enum WINML_WEIGHT_ENCODING
    {
        WINML_WEIGHT_ENCODING_UNKNOWN	= 0,
        WINML_WEIGHT_ENCODING_FLOAT	= 1,
        WINML_WEIGHT_ENCODING_INTEGER	= 2,
        WINML_WEIGHT_ENCODING_CODEBOOK	= 3
    } 	WINML_WEIGHT_ENCODING;



extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0003_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0003_v0_0_s_ifspec;

#ifndef __IWinMLModelWeightFormat_INTERFACE_DEFINED__
#define __IWinMLModelWeightFormat_INTERFACE_DEFINED__

/* interface IWinMLModelWeightFormat */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelWeightFormat;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("f2bde5d5-80b2-4268-9e99-ba5fd1d87195")
    IWinMLModelWeightFormat : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetEncoding( 
            /* [retval][out] */ WINML_WEIGHT_ENCODING *encoding) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetBitsPerElement( 
            /* [retval][out] */ UINT32 *bits) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetExponentBits( 
            /* [retval][out] */ UINT32 *bits) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetBlockSize( 
            /* [retval][out] */ UINT32 *elements) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetElementCount( 
            /* [retval][out] */ UINT64 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetByteCount( 
            /* [retval][out] */ UINT64 *bytes) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelWeightFormatVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelWeightFormat * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelWeightFormat * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelWeightFormat * This);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormat, GetEncoding)
        HRESULT ( STDMETHODCALLTYPE *GetEncoding )( 
            IWinMLModelWeightFormat * This,
            /* [retval][out] */ WINML_WEIGHT_ENCODING *encoding);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormat, GetBitsPerElement)
        HRESULT ( STDMETHODCALLTYPE *GetBitsPerElement )( 
            IWinMLModelWeightFormat * This,
            /* [retval][out] */ UINT32 *bits);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormat, GetExponentBits)
        HRESULT ( STDMETHODCALLTYPE *GetExponentBits )( 
            IWinMLModelWeightFormat * This,
            /* [retval][out] */ UINT32 *bits);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormat, GetBlockSize)
        HRESULT ( STDMETHODCALLTYPE *GetBlockSize )( 
            IWinMLModelWeightFormat * This,
            /* [retval][out] */ UINT32 *elements);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormat, GetElementCount)
        HRESULT ( STDMETHODCALLTYPE *GetElementCount )( 
            IWinMLModelWeightFormat * This,
            /* [retval][out] */ UINT64 *count);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormat, GetByteCount)
        HRESULT ( STDMETHODCALLTYPE *GetByteCount )( 
            IWinMLModelWeightFormat * This,
            /* [retval][out] */ UINT64 *bytes);
        
        END_INTERFACE
    } IWinMLModelWeightFormatVtbl;

    interface IWinMLModelWeightFormat
    {
        CONST_VTBL struct IWinMLModelWeightFormatVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelWeightFormat_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelWeightFormat_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelWeightFormat_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelWeightFormat_GetEncoding(This,encoding)	\
    ( (This)->lpVtbl -> GetEncoding(This,encoding) ) 

#define IWinMLModelWeightFormat_GetBitsPerElement(This,bits)	\
    ( (This)->lpVtbl -> GetBitsPerElement(This,bits) ) 

#define IWinMLModelWeightFormat_GetExponentBits(This,bits)	\
    ( (This)->lpVtbl -> GetExponentBits(This,bits) ) 

#define IWinMLModelWeightFormat_GetBlockSize(This,elements)	\
    ( (This)->lpVtbl -> GetBlockSize(This,elements) ) 

#define IWinMLModelWeightFormat_GetElementCount(This,count)	\
    ( (This)->lpVtbl -> GetElementCount(This,count) ) 

#define IWinMLModelWeightFormat_GetByteCount(This,bytes)	\
    ( (This)->lpVtbl -> GetByteCount(This,bytes) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelWeightFormat_INTERFACE_DEFINED__ */


#ifndef __IWinMLModelWeightFormats_INTERFACE_DEFINED__
#define __IWinMLModelWeightFormats_INTERFACE_DEFINED__

/* interface IWinMLModelWeightFormats */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelWeightFormats;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("56066f5a-079a-4890-8b2f-24c0cddd549c")
    IWinMLModelWeightFormats : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetWeightFormatCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetWeightFormat( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ IWinMLModelWeightFormat **format) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetWeightDescription( 
            /* [out] */ BOOL *hasDescription,
            /* [string][out] */ LPWSTR *description) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelWeightFormatsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelWeightFormats * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelWeightFormats * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelWeightFormats * This);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormats, GetWeightFormatCount)
        HRESULT ( STDMETHODCALLTYPE *GetWeightFormatCount )( 
            IWinMLModelWeightFormats * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormats, GetWeightFormat)
        HRESULT ( STDMETHODCALLTYPE *GetWeightFormat )( 
            IWinMLModelWeightFormats * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ IWinMLModelWeightFormat **format);
        
        DECLSPEC_XFGVIRT(IWinMLModelWeightFormats, GetWeightDescription)
        HRESULT ( STDMETHODCALLTYPE *GetWeightDescription )( 
            IWinMLModelWeightFormats * This,
            /* [out] */ BOOL *hasDescription,
            /* [string][out] */ LPWSTR *description);
        
        END_INTERFACE
    } IWinMLModelWeightFormatsVtbl;

    interface IWinMLModelWeightFormats
    {
        CONST_VTBL struct IWinMLModelWeightFormatsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelWeightFormats_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelWeightFormats_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelWeightFormats_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelWeightFormats_GetWeightFormatCount(This,count)	\
    ( (This)->lpVtbl -> GetWeightFormatCount(This,count) ) 

#define IWinMLModelWeightFormats_GetWeightFormat(This,index,format)	\
    ( (This)->lpVtbl -> GetWeightFormat(This,index,format) ) 

#define IWinMLModelWeightFormats_GetWeightDescription(This,hasDescription,description)	\
    ( (This)->lpVtbl -> GetWeightDescription(This,hasDescription,description) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelWeightFormats_INTERFACE_DEFINED__ */


#ifndef __IWinMLPipelineBuilder_INTERFACE_DEFINED__
#define __IWinMLPipelineBuilder_INTERFACE_DEFINED__

/* interface IWinMLPipelineBuilder */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLPipelineBuilder;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("3bcfcf5a-8b40-4931-9812-d84679123006")
    IWinMLPipelineBuilder : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE AddModelStage( 
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [string][unique][in] */ LPCWSTR debugName,
            /* [retval][out] */ IWinMLStage **stage) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE AddProcessorStage( 
            /* [in] */ IWinMLProcessor *processor,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [string][unique][in] */ LPCWSTR debugName,
            /* [retval][out] */ IWinMLStage **stage) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Connect( 
            /* [in] */ IWinMLStage *sourceStage,
            /* [in] */ UINT32 sourceOutputIndex,
            /* [in] */ IWinMLStage *targetStage,
            /* [in] */ UINT32 targetInputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ConnectNextIteration( 
            /* [in] */ IWinMLStage *sourceStage,
            /* [in] */ UINT32 sourceOutputIndex,
            /* [in] */ IWinMLStage *targetStage,
            /* [in] */ UINT32 targetInputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Build( 
            /* [retval][out] */ IWinMLPipeline **pipeline) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLPipelineBuilderVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLPipelineBuilder * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLPipelineBuilder * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLPipelineBuilder * This);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineBuilder, AddModelStage)
        HRESULT ( STDMETHODCALLTYPE *AddModelStage )( 
            IWinMLPipelineBuilder * This,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [string][unique][in] */ LPCWSTR debugName,
            /* [retval][out] */ IWinMLStage **stage);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineBuilder, AddProcessorStage)
        HRESULT ( STDMETHODCALLTYPE *AddProcessorStage )( 
            IWinMLPipelineBuilder * This,
            /* [in] */ IWinMLProcessor *processor,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [string][unique][in] */ LPCWSTR debugName,
            /* [retval][out] */ IWinMLStage **stage);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineBuilder, Connect)
        HRESULT ( STDMETHODCALLTYPE *Connect )( 
            IWinMLPipelineBuilder * This,
            /* [in] */ IWinMLStage *sourceStage,
            /* [in] */ UINT32 sourceOutputIndex,
            /* [in] */ IWinMLStage *targetStage,
            /* [in] */ UINT32 targetInputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineBuilder, ConnectNextIteration)
        HRESULT ( STDMETHODCALLTYPE *ConnectNextIteration )( 
            IWinMLPipelineBuilder * This,
            /* [in] */ IWinMLStage *sourceStage,
            /* [in] */ UINT32 sourceOutputIndex,
            /* [in] */ IWinMLStage *targetStage,
            /* [in] */ UINT32 targetInputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineBuilder, Build)
        HRESULT ( STDMETHODCALLTYPE *Build )( 
            IWinMLPipelineBuilder * This,
            /* [retval][out] */ IWinMLPipeline **pipeline);
        
        END_INTERFACE
    } IWinMLPipelineBuilderVtbl;

    interface IWinMLPipelineBuilder
    {
        CONST_VTBL struct IWinMLPipelineBuilderVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLPipelineBuilder_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLPipelineBuilder_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLPipelineBuilder_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLPipelineBuilder_AddModelStage(This,model,target,debugName,stage)	\
    ( (This)->lpVtbl -> AddModelStage(This,model,target,debugName,stage) ) 

#define IWinMLPipelineBuilder_AddProcessorStage(This,processor,target,debugName,stage)	\
    ( (This)->lpVtbl -> AddProcessorStage(This,processor,target,debugName,stage) ) 

#define IWinMLPipelineBuilder_Connect(This,sourceStage,sourceOutputIndex,targetStage,targetInputIndex)	\
    ( (This)->lpVtbl -> Connect(This,sourceStage,sourceOutputIndex,targetStage,targetInputIndex) ) 

#define IWinMLPipelineBuilder_ConnectNextIteration(This,sourceStage,sourceOutputIndex,targetStage,targetInputIndex)	\
    ( (This)->lpVtbl -> ConnectNextIteration(This,sourceStage,sourceOutputIndex,targetStage,targetInputIndex) ) 

#define IWinMLPipelineBuilder_Build(This,pipeline)	\
    ( (This)->lpVtbl -> Build(This,pipeline) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLPipelineBuilder_INTERFACE_DEFINED__ */


#ifndef __IWinMLStage_INTERFACE_DEFINED__
#define __IWinMLStage_INTERFACE_DEFINED__

/* interface IWinMLStage */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStage;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("88596a2b-24fe-476e-bc90-c37161edb477")
    IWinMLStage : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetDebugName( 
            /* [string][out] */ LPCWSTR *debugName) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE BindInput( 
            /* [in] */ UINT32 index,
            /* [in] */ IWinMLTensor *tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE BindOutput( 
            /* [in] */ UINT32 index,
            /* [in] */ IWinMLTensor *tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutput( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE RequestOutput( 
            /* [in] */ UINT32 index) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ResetOutput( 
            /* [in] */ UINT32 index) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetExecutionTarget( 
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStageVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStage * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStage * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStage * This);
        
        DECLSPEC_XFGVIRT(IWinMLStage, GetDebugName)
        HRESULT ( STDMETHODCALLTYPE *GetDebugName )( 
            IWinMLStage * This,
            /* [string][out] */ LPCWSTR *debugName);
        
        DECLSPEC_XFGVIRT(IWinMLStage, BindInput)
        HRESULT ( STDMETHODCALLTYPE *BindInput )( 
            IWinMLStage * This,
            /* [in] */ UINT32 index,
            /* [in] */ IWinMLTensor *tensor);
        
        DECLSPEC_XFGVIRT(IWinMLStage, BindOutput)
        HRESULT ( STDMETHODCALLTYPE *BindOutput )( 
            IWinMLStage * This,
            /* [in] */ UINT32 index,
            /* [in] */ IWinMLTensor *tensor);
        
        DECLSPEC_XFGVIRT(IWinMLStage, GetOutput)
        HRESULT ( STDMETHODCALLTYPE *GetOutput )( 
            IWinMLStage * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLStage, RequestOutput)
        HRESULT ( STDMETHODCALLTYPE *RequestOutput )( 
            IWinMLStage * This,
            /* [in] */ UINT32 index);
        
        DECLSPEC_XFGVIRT(IWinMLStage, ResetOutput)
        HRESULT ( STDMETHODCALLTYPE *ResetOutput )( 
            IWinMLStage * This,
            /* [in] */ UINT32 index);
        
        DECLSPEC_XFGVIRT(IWinMLStage, GetExecutionTarget)
        HRESULT ( STDMETHODCALLTYPE *GetExecutionTarget )( 
            IWinMLStage * This,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        END_INTERFACE
    } IWinMLStageVtbl;

    interface IWinMLStage
    {
        CONST_VTBL struct IWinMLStageVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStage_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStage_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStage_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStage_GetDebugName(This,debugName)	\
    ( (This)->lpVtbl -> GetDebugName(This,debugName) ) 

#define IWinMLStage_BindInput(This,index,tensor)	\
    ( (This)->lpVtbl -> BindInput(This,index,tensor) ) 

#define IWinMLStage_BindOutput(This,index,tensor)	\
    ( (This)->lpVtbl -> BindOutput(This,index,tensor) ) 

#define IWinMLStage_GetOutput(This,index,tensor)	\
    ( (This)->lpVtbl -> GetOutput(This,index,tensor) ) 

#define IWinMLStage_RequestOutput(This,index)	\
    ( (This)->lpVtbl -> RequestOutput(This,index) ) 

#define IWinMLStage_ResetOutput(This,index)	\
    ( (This)->lpVtbl -> ResetOutput(This,index) ) 

#define IWinMLStage_GetExecutionTarget(This,target)	\
    ( (This)->lpVtbl -> GetExecutionTarget(This,target) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStage_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0007 */
/* [local] */ 

typedef struct WINML_HOST_BUFFER_BINDING
    {
    UINT32 index;
    WINML_TENSOR_DESC desc;
    UINT64 byteCount;
    /* [size_is] */ BYTE *data;
    WINML_TENSOR_ACCESS_MODE accessMode;
    } 	WINML_HOST_BUFFER_BINDING;



extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0007_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0007_v0_0_s_ifspec;

#ifndef __IWinMLStageHostBuffers_INTERFACE_DEFINED__
#define __IWinMLStageHostBuffers_INTERFACE_DEFINED__

/* interface IWinMLStageHostBuffers */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStageHostBuffers;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a53a28b2-b597-4773-9c5f-aadfb1945ad6")
    IWinMLStageHostBuffers : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE BindHostBuffers( 
            /* [in] */ UINT32 inputCount,
            /* [size_is][in] */ const WINML_HOST_BUFFER_BINDING *inputs,
            /* [in] */ UINT32 outputCount,
            /* [size_is][in] */ const WINML_HOST_BUFFER_BINDING *outputs,
            /* [unique][in] */ IUnknown *lifetimeKeepAlive) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStageHostBuffersVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStageHostBuffers * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStageHostBuffers * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStageHostBuffers * This);
        
        DECLSPEC_XFGVIRT(IWinMLStageHostBuffers, BindHostBuffers)
        HRESULT ( STDMETHODCALLTYPE *BindHostBuffers )( 
            IWinMLStageHostBuffers * This,
            /* [in] */ UINT32 inputCount,
            /* [size_is][in] */ const WINML_HOST_BUFFER_BINDING *inputs,
            /* [in] */ UINT32 outputCount,
            /* [size_is][in] */ const WINML_HOST_BUFFER_BINDING *outputs,
            /* [unique][in] */ IUnknown *lifetimeKeepAlive);
        
        END_INTERFACE
    } IWinMLStageHostBuffersVtbl;

    interface IWinMLStageHostBuffers
    {
        CONST_VTBL struct IWinMLStageHostBuffersVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStageHostBuffers_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStageHostBuffers_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStageHostBuffers_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStageHostBuffers_BindHostBuffers(This,inputCount,inputs,outputCount,outputs,lifetimeKeepAlive)	\
    ( (This)->lpVtbl -> BindHostBuffers(This,inputCount,inputs,outputCount,outputs,lifetimeKeepAlive) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStageHostBuffers_INTERFACE_DEFINED__ */


#ifndef __IWinMLStageSchema_INTERFACE_DEFINED__
#define __IWinMLStageSchema_INTERFACE_DEFINED__

/* interface IWinMLStageSchema */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStageSchema;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("41f17eb8-1b18-4eb6-b628-dd93d669f401")
    IWinMLStageSchema : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetInputCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetInputTensorDesc( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputTensorDesc( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStageSchemaVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStageSchema * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStageSchema * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStageSchema * This);
        
        DECLSPEC_XFGVIRT(IWinMLStageSchema, GetInputCount)
        HRESULT ( STDMETHODCALLTYPE *GetInputCount )( 
            IWinMLStageSchema * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLStageSchema, GetInputTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetInputTensorDesc )( 
            IWinMLStageSchema * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc);
        
        DECLSPEC_XFGVIRT(IWinMLStageSchema, GetOutputCount)
        HRESULT ( STDMETHODCALLTYPE *GetOutputCount )( 
            IWinMLStageSchema * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLStageSchema, GetOutputTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetOutputTensorDesc )( 
            IWinMLStageSchema * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc);
        
        END_INTERFACE
    } IWinMLStageSchemaVtbl;

    interface IWinMLStageSchema
    {
        CONST_VTBL struct IWinMLStageSchemaVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStageSchema_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStageSchema_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStageSchema_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStageSchema_GetInputCount(This,count)	\
    ( (This)->lpVtbl -> GetInputCount(This,count) ) 

#define IWinMLStageSchema_GetInputTensorDesc(This,index,desc)	\
    ( (This)->lpVtbl -> GetInputTensorDesc(This,index,desc) ) 

#define IWinMLStageSchema_GetOutputCount(This,count)	\
    ( (This)->lpVtbl -> GetOutputCount(This,count) ) 

#define IWinMLStageSchema_GetOutputTensorDesc(This,index,desc)	\
    ( (This)->lpVtbl -> GetOutputTensorDesc(This,index,desc) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStageSchema_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0009 */
/* [local] */ 

typedef 
enum WINML_STAGE_PLACEMENT_COVERAGE
    {
        WINML_STAGE_PLACEMENT_COVERAGE_UNKNOWN	= 0,
        WINML_STAGE_PLACEMENT_COVERAGE_FULL	= 1,
        WINML_STAGE_PLACEMENT_COVERAGE_PARTIAL	= 2,
        WINML_STAGE_PLACEMENT_COVERAGE_NONE	= 3
    } 	WINML_STAGE_PLACEMENT_COVERAGE;

typedef 
enum WINML_STAGE_WORK_IMPLEMENTATION
    {
        WINML_STAGE_WORK_IMPLEMENTATION_UNKNOWN	= 0,
        WINML_STAGE_WORK_IMPLEMENTATION_CPU	= 1,
        WINML_STAGE_WORK_IMPLEMENTATION_D3D12_DRIVER	= 2,
        WINML_STAGE_WORK_IMPLEMENTATION_D3D12_SHADER	= 3,
        WINML_STAGE_WORK_IMPLEMENTATION_DIRECTML	= 4,
        WINML_STAGE_WORK_IMPLEMENTATION_WEBGPU	= 5,
        WINML_STAGE_WORK_IMPLEMENTATION_VENDOR_LIBRARY	= 6
    } 	WINML_STAGE_WORK_IMPLEMENTATION;

typedef 
enum WINML_STAGE_WORK_UNIT
    {
        WINML_STAGE_WORK_UNIT_UNKNOWN	= 0,
        WINML_STAGE_WORK_UNIT_GRAPH_NODE	= 1,
        WINML_STAGE_WORK_UNIT_COMPILED_SUBGRAPH	= 2,
        WINML_STAGE_WORK_UNIT_MODEL_LAYER	= 3,
        WINML_STAGE_WORK_UNIT_STAGE	= 4
    } 	WINML_STAGE_WORK_UNIT;



extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0009_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0009_v0_0_s_ifspec;

#ifndef __IWinMLStageWorkShare_INTERFACE_DEFINED__
#define __IWinMLStageWorkShare_INTERFACE_DEFINED__

/* interface IWinMLStageWorkShare */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStageWorkShare;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d6b538b8-2cd8-4875-8647-5ca583f4bf0c")
    IWinMLStageWorkShare : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetDeviceKind( 
            /* [retval][out] */ WINML_EXECUTION_TARGET_KIND *kind) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetAdapterLuid( 
            /* [out] */ BOOL *hasLuid,
            /* [out] */ LUID *adapterLuid) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetImplementation( 
            /* [retval][out] */ WINML_STAGE_WORK_IMPLEMENTATION *implementation) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetUnitCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStageWorkShareVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStageWorkShare * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStageWorkShare * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStageWorkShare * This);
        
        DECLSPEC_XFGVIRT(IWinMLStageWorkShare, GetDeviceKind)
        HRESULT ( STDMETHODCALLTYPE *GetDeviceKind )( 
            IWinMLStageWorkShare * This,
            /* [retval][out] */ WINML_EXECUTION_TARGET_KIND *kind);
        
        DECLSPEC_XFGVIRT(IWinMLStageWorkShare, GetAdapterLuid)
        HRESULT ( STDMETHODCALLTYPE *GetAdapterLuid )( 
            IWinMLStageWorkShare * This,
            /* [out] */ BOOL *hasLuid,
            /* [out] */ LUID *adapterLuid);
        
        DECLSPEC_XFGVIRT(IWinMLStageWorkShare, GetImplementation)
        HRESULT ( STDMETHODCALLTYPE *GetImplementation )( 
            IWinMLStageWorkShare * This,
            /* [retval][out] */ WINML_STAGE_WORK_IMPLEMENTATION *implementation);
        
        DECLSPEC_XFGVIRT(IWinMLStageWorkShare, GetUnitCount)
        HRESULT ( STDMETHODCALLTYPE *GetUnitCount )( 
            IWinMLStageWorkShare * This,
            /* [retval][out] */ UINT32 *count);
        
        END_INTERFACE
    } IWinMLStageWorkShareVtbl;

    interface IWinMLStageWorkShare
    {
        CONST_VTBL struct IWinMLStageWorkShareVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStageWorkShare_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStageWorkShare_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStageWorkShare_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStageWorkShare_GetDeviceKind(This,kind)	\
    ( (This)->lpVtbl -> GetDeviceKind(This,kind) ) 

#define IWinMLStageWorkShare_GetAdapterLuid(This,hasLuid,adapterLuid)	\
    ( (This)->lpVtbl -> GetAdapterLuid(This,hasLuid,adapterLuid) ) 

#define IWinMLStageWorkShare_GetImplementation(This,implementation)	\
    ( (This)->lpVtbl -> GetImplementation(This,implementation) ) 

#define IWinMLStageWorkShare_GetUnitCount(This,count)	\
    ( (This)->lpVtbl -> GetUnitCount(This,count) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStageWorkShare_INTERFACE_DEFINED__ */


#ifndef __IWinMLStageExecutionDiagnostics_INTERFACE_DEFINED__
#define __IWinMLStageExecutionDiagnostics_INTERFACE_DEFINED__

/* interface IWinMLStageExecutionDiagnostics */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStageExecutionDiagnostics;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("5fd646ac-5f56-42fb-9ea5-cee1c39feb22")
    IWinMLStageExecutionDiagnostics : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetPlacementCoverage( 
            /* [retval][out] */ WINML_STAGE_PLACEMENT_COVERAGE *coverage) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPlacementDescription( 
            /* [out] */ BOOL *hasDescription,
            /* [string][out] */ LPWSTR *description) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetWorkUnit( 
            /* [retval][out] */ WINML_STAGE_WORK_UNIT *unit) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetWorkShareCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetWorkShare( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ IWinMLStageWorkShare **share) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetExecutionDiagnosticsEnabled( 
            /* [in] */ BOOL enabled) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetExecutionDiagnosticsEnabled( 
            /* [retval][out] */ BOOL *enabled) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStageExecutionDiagnosticsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStageExecutionDiagnostics * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStageExecutionDiagnostics * This);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, GetPlacementCoverage)
        HRESULT ( STDMETHODCALLTYPE *GetPlacementCoverage )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [retval][out] */ WINML_STAGE_PLACEMENT_COVERAGE *coverage);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, GetPlacementDescription)
        HRESULT ( STDMETHODCALLTYPE *GetPlacementDescription )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [out] */ BOOL *hasDescription,
            /* [string][out] */ LPWSTR *description);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, GetWorkUnit)
        HRESULT ( STDMETHODCALLTYPE *GetWorkUnit )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [retval][out] */ WINML_STAGE_WORK_UNIT *unit);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, GetWorkShareCount)
        HRESULT ( STDMETHODCALLTYPE *GetWorkShareCount )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, GetWorkShare)
        HRESULT ( STDMETHODCALLTYPE *GetWorkShare )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ IWinMLStageWorkShare **share);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, SetExecutionDiagnosticsEnabled)
        HRESULT ( STDMETHODCALLTYPE *SetExecutionDiagnosticsEnabled )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [in] */ BOOL enabled);
        
        DECLSPEC_XFGVIRT(IWinMLStageExecutionDiagnostics, GetExecutionDiagnosticsEnabled)
        HRESULT ( STDMETHODCALLTYPE *GetExecutionDiagnosticsEnabled )( 
            IWinMLStageExecutionDiagnostics * This,
            /* [retval][out] */ BOOL *enabled);
        
        END_INTERFACE
    } IWinMLStageExecutionDiagnosticsVtbl;

    interface IWinMLStageExecutionDiagnostics
    {
        CONST_VTBL struct IWinMLStageExecutionDiagnosticsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStageExecutionDiagnostics_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStageExecutionDiagnostics_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStageExecutionDiagnostics_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStageExecutionDiagnostics_GetPlacementCoverage(This,coverage)	\
    ( (This)->lpVtbl -> GetPlacementCoverage(This,coverage) ) 

#define IWinMLStageExecutionDiagnostics_GetPlacementDescription(This,hasDescription,description)	\
    ( (This)->lpVtbl -> GetPlacementDescription(This,hasDescription,description) ) 

#define IWinMLStageExecutionDiagnostics_GetWorkUnit(This,unit)	\
    ( (This)->lpVtbl -> GetWorkUnit(This,unit) ) 

#define IWinMLStageExecutionDiagnostics_GetWorkShareCount(This,count)	\
    ( (This)->lpVtbl -> GetWorkShareCount(This,count) ) 

#define IWinMLStageExecutionDiagnostics_GetWorkShare(This,index,share)	\
    ( (This)->lpVtbl -> GetWorkShare(This,index,share) ) 

#define IWinMLStageExecutionDiagnostics_SetExecutionDiagnosticsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> SetExecutionDiagnosticsEnabled(This,enabled) ) 

#define IWinMLStageExecutionDiagnostics_GetExecutionDiagnosticsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> GetExecutionDiagnosticsEnabled(This,enabled) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStageExecutionDiagnostics_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0011 */
/* [local] */ 

typedef 
enum WINML_SPECULATIVE_ROLLBACK_BOUND
    {
        WINML_SPECULATIVE_ROLLBACK_BOUND_UNKNOWN	= 0,
        WINML_SPECULATIVE_ROLLBACK_BOUND_UNSUPPORTED	= 1,
        WINML_SPECULATIVE_ROLLBACK_BOUND_UNBOUNDED	= 2,
        WINML_SPECULATIVE_ROLLBACK_BOUND_BOUNDED	= 3
    } 	WINML_SPECULATIVE_ROLLBACK_BOUND;

typedef 
enum WINML_SPECULATIVE_RESIDENCY
    {
        WINML_SPECULATIVE_RESIDENCY_UNKNOWN	= 0,
        WINML_SPECULATIVE_RESIDENCY_HOST	= 1,
        WINML_SPECULATIVE_RESIDENCY_DEVICE_WITH_HOST_READBACK	= 2
    } 	WINML_SPECULATIVE_RESIDENCY;

typedef struct WINML_SPECULATIVE_CAPABILITIES
    {
    UINT32 maxProposedStepWidth;
    UINT32 maxLogitRowsPerStep;
    WINML_SPECULATIVE_ROLLBACK_BOUND rollbackBound;
    UINT64 maxRollbackDepth;
    WINML_SPECULATIVE_RESIDENCY residency;
    UINT32 maxDraftTokens;
    } 	WINML_SPECULATIVE_CAPABILITIES;



extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0011_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0011_v0_0_s_ifspec;

#ifndef __IWinMLStatefulStage_INTERFACE_DEFINED__
#define __IWinMLStatefulStage_INTERFACE_DEFINED__

/* interface IWinMLStatefulStage */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStatefulStage;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d058a861-844c-435f-b820-2f3dd06754e4")
    IWinMLStatefulStage : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetSequenceCapacity( 
            /* [retval][out] */ UINT64 *capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDeclaredSequenceCapacity( 
            /* [out] */ WINML_SEQUENCE_CAPACITY_DISCLOSURE *disclosure,
            /* [out] */ UINT64 *capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSequencePosition( 
            /* [retval][out] */ UINT64 *position) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE RewindTo( 
            /* [in] */ UINT64 position) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetSequenceCapacity( 
            /* [in] */ UINT64 capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSpeculativeCapabilities( 
            /* [retval][out] */ WINML_SPECULATIVE_CAPABILITIES *capabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE StepAllPositions( 
            /* [size_is][in] */ const INT32 *tokens,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][out] */ FLOAT *logits,
            /* [in] */ UINT64 logitCapacityElements,
            /* [out] */ UINT32 *rowsWritten,
            /* [out] */ UINT32 *rowStride) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CommitAcceptedPrefix( 
            /* [in] */ UINT32 acceptedCount,
            /* [retval][out] */ UINT64 *position) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ProposeDraftTokens( 
            /* [in] */ INT32 pendingToken,
            /* [in] */ UINT32 maxTokenCount,
            /* [length_is][size_is][out] */ INT32 *tokens,
            /* [out] */ UINT32 *tokenCount) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStatefulStageVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStatefulStage * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStatefulStage * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStatefulStage * This);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, GetSequenceCapacity)
        HRESULT ( STDMETHODCALLTYPE *GetSequenceCapacity )( 
            IWinMLStatefulStage * This,
            /* [retval][out] */ UINT64 *capacity);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, GetDeclaredSequenceCapacity)
        HRESULT ( STDMETHODCALLTYPE *GetDeclaredSequenceCapacity )( 
            IWinMLStatefulStage * This,
            /* [out] */ WINML_SEQUENCE_CAPACITY_DISCLOSURE *disclosure,
            /* [out] */ UINT64 *capacity);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, GetSequencePosition)
        HRESULT ( STDMETHODCALLTYPE *GetSequencePosition )( 
            IWinMLStatefulStage * This,
            /* [retval][out] */ UINT64 *position);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, RewindTo)
        HRESULT ( STDMETHODCALLTYPE *RewindTo )( 
            IWinMLStatefulStage * This,
            /* [in] */ UINT64 position);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, SetSequenceCapacity)
        HRESULT ( STDMETHODCALLTYPE *SetSequenceCapacity )( 
            IWinMLStatefulStage * This,
            /* [in] */ UINT64 capacity);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, GetSpeculativeCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetSpeculativeCapabilities )( 
            IWinMLStatefulStage * This,
            /* [retval][out] */ WINML_SPECULATIVE_CAPABILITIES *capabilities);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, StepAllPositions)
        HRESULT ( STDMETHODCALLTYPE *StepAllPositions )( 
            IWinMLStatefulStage * This,
            /* [size_is][in] */ const INT32 *tokens,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][out] */ FLOAT *logits,
            /* [in] */ UINT64 logitCapacityElements,
            /* [out] */ UINT32 *rowsWritten,
            /* [out] */ UINT32 *rowStride);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, CommitAcceptedPrefix)
        HRESULT ( STDMETHODCALLTYPE *CommitAcceptedPrefix )( 
            IWinMLStatefulStage * This,
            /* [in] */ UINT32 acceptedCount,
            /* [retval][out] */ UINT64 *position);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStage, ProposeDraftTokens)
        HRESULT ( STDMETHODCALLTYPE *ProposeDraftTokens )( 
            IWinMLStatefulStage * This,
            /* [in] */ INT32 pendingToken,
            /* [in] */ UINT32 maxTokenCount,
            /* [length_is][size_is][out] */ INT32 *tokens,
            /* [out] */ UINT32 *tokenCount);
        
        END_INTERFACE
    } IWinMLStatefulStageVtbl;

    interface IWinMLStatefulStage
    {
        CONST_VTBL struct IWinMLStatefulStageVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStatefulStage_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStatefulStage_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStatefulStage_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStatefulStage_GetSequenceCapacity(This,capacity)	\
    ( (This)->lpVtbl -> GetSequenceCapacity(This,capacity) ) 

#define IWinMLStatefulStage_GetDeclaredSequenceCapacity(This,disclosure,capacity)	\
    ( (This)->lpVtbl -> GetDeclaredSequenceCapacity(This,disclosure,capacity) ) 

#define IWinMLStatefulStage_GetSequencePosition(This,position)	\
    ( (This)->lpVtbl -> GetSequencePosition(This,position) ) 

#define IWinMLStatefulStage_RewindTo(This,position)	\
    ( (This)->lpVtbl -> RewindTo(This,position) ) 

#define IWinMLStatefulStage_SetSequenceCapacity(This,capacity)	\
    ( (This)->lpVtbl -> SetSequenceCapacity(This,capacity) ) 

#define IWinMLStatefulStage_GetSpeculativeCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetSpeculativeCapabilities(This,capabilities) ) 

#define IWinMLStatefulStage_StepAllPositions(This,tokens,tokenCount,logits,logitCapacityElements,rowsWritten,rowStride)	\
    ( (This)->lpVtbl -> StepAllPositions(This,tokens,tokenCount,logits,logitCapacityElements,rowsWritten,rowStride) ) 

#define IWinMLStatefulStage_CommitAcceptedPrefix(This,acceptedCount,position)	\
    ( (This)->lpVtbl -> CommitAcceptedPrefix(This,acceptedCount,position) ) 

#define IWinMLStatefulStage_ProposeDraftTokens(This,pendingToken,maxTokenCount,tokens,tokenCount)	\
    ( (This)->lpVtbl -> ProposeDraftTokens(This,pendingToken,maxTokenCount,tokens,tokenCount) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStatefulStage_INTERFACE_DEFINED__ */


#ifndef __IWinMLStatefulStageOptions_INTERFACE_DEFINED__
#define __IWinMLStatefulStageOptions_INTERFACE_DEFINED__

/* interface IWinMLStatefulStageOptions */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStatefulStageOptions;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("6a2c9e2b-6a1f-4c3d-9b0e-6f6d6a2f7a5c")
    IWinMLStatefulStageOptions : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetSequenceCapacityHint( 
            /* [in] */ UINT64 capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSequenceCapacityHint( 
            /* [retval][out] */ UINT64 *capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetCallerOwnsStateTensors( 
            /* [in] */ BOOL value) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCallerOwnsStateTensors( 
            /* [retval][out] */ BOOL *value) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE AddStateTensorPair( 
            /* [in] */ UINT32 inputIndex,
            /* [in] */ UINT32 outputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ClearStateTensorPairs( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetStateTensorPairCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetStateTensorPair( 
            /* [in] */ UINT32 pairIndex,
            /* [out] */ UINT32 *inputIndex,
            /* [out] */ UINT32 *outputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetDraftTokenLimitHint( 
            /* [in] */ UINT32 count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDraftTokenLimitHint( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetModelDraftPredictorEnabled( 
            /* [in] */ BOOL enabled) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetModelDraftPredictorEnabled( 
            /* [retval][out] */ BOOL *enabled) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetDraftPredictorPath( 
            /* [string][unique][in] */ LPCWSTR path) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDraftPredictorPath( 
            /* [string][out] */ LPCWSTR *path) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStatefulStageOptionsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStatefulStageOptions * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStatefulStageOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, SetSequenceCapacityHint)
        HRESULT ( STDMETHODCALLTYPE *SetSequenceCapacityHint )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ UINT64 capacity);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetSequenceCapacityHint)
        HRESULT ( STDMETHODCALLTYPE *GetSequenceCapacityHint )( 
            IWinMLStatefulStageOptions * This,
            /* [retval][out] */ UINT64 *capacity);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, SetCallerOwnsStateTensors)
        HRESULT ( STDMETHODCALLTYPE *SetCallerOwnsStateTensors )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ BOOL value);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetCallerOwnsStateTensors)
        HRESULT ( STDMETHODCALLTYPE *GetCallerOwnsStateTensors )( 
            IWinMLStatefulStageOptions * This,
            /* [retval][out] */ BOOL *value);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, AddStateTensorPair)
        HRESULT ( STDMETHODCALLTYPE *AddStateTensorPair )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ UINT32 inputIndex,
            /* [in] */ UINT32 outputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, ClearStateTensorPairs)
        HRESULT ( STDMETHODCALLTYPE *ClearStateTensorPairs )( 
            IWinMLStatefulStageOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetStateTensorPairCount)
        HRESULT ( STDMETHODCALLTYPE *GetStateTensorPairCount )( 
            IWinMLStatefulStageOptions * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetStateTensorPair)
        HRESULT ( STDMETHODCALLTYPE *GetStateTensorPair )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ UINT32 pairIndex,
            /* [out] */ UINT32 *inputIndex,
            /* [out] */ UINT32 *outputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, SetDraftTokenLimitHint)
        HRESULT ( STDMETHODCALLTYPE *SetDraftTokenLimitHint )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ UINT32 count);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetDraftTokenLimitHint)
        HRESULT ( STDMETHODCALLTYPE *GetDraftTokenLimitHint )( 
            IWinMLStatefulStageOptions * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, SetModelDraftPredictorEnabled)
        HRESULT ( STDMETHODCALLTYPE *SetModelDraftPredictorEnabled )( 
            IWinMLStatefulStageOptions * This,
            /* [in] */ BOOL enabled);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetModelDraftPredictorEnabled)
        HRESULT ( STDMETHODCALLTYPE *GetModelDraftPredictorEnabled )( 
            IWinMLStatefulStageOptions * This,
            /* [retval][out] */ BOOL *enabled);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, SetDraftPredictorPath)
        HRESULT ( STDMETHODCALLTYPE *SetDraftPredictorPath )( 
            IWinMLStatefulStageOptions * This,
            /* [string][unique][in] */ LPCWSTR path);
        
        DECLSPEC_XFGVIRT(IWinMLStatefulStageOptions, GetDraftPredictorPath)
        HRESULT ( STDMETHODCALLTYPE *GetDraftPredictorPath )( 
            IWinMLStatefulStageOptions * This,
            /* [string][out] */ LPCWSTR *path);
        
        END_INTERFACE
    } IWinMLStatefulStageOptionsVtbl;

    interface IWinMLStatefulStageOptions
    {
        CONST_VTBL struct IWinMLStatefulStageOptionsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStatefulStageOptions_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStatefulStageOptions_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStatefulStageOptions_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStatefulStageOptions_SetSequenceCapacityHint(This,capacity)	\
    ( (This)->lpVtbl -> SetSequenceCapacityHint(This,capacity) ) 

#define IWinMLStatefulStageOptions_GetSequenceCapacityHint(This,capacity)	\
    ( (This)->lpVtbl -> GetSequenceCapacityHint(This,capacity) ) 

#define IWinMLStatefulStageOptions_SetCallerOwnsStateTensors(This,value)	\
    ( (This)->lpVtbl -> SetCallerOwnsStateTensors(This,value) ) 

#define IWinMLStatefulStageOptions_GetCallerOwnsStateTensors(This,value)	\
    ( (This)->lpVtbl -> GetCallerOwnsStateTensors(This,value) ) 

#define IWinMLStatefulStageOptions_AddStateTensorPair(This,inputIndex,outputIndex)	\
    ( (This)->lpVtbl -> AddStateTensorPair(This,inputIndex,outputIndex) ) 

#define IWinMLStatefulStageOptions_ClearStateTensorPairs(This)	\
    ( (This)->lpVtbl -> ClearStateTensorPairs(This) ) 

#define IWinMLStatefulStageOptions_GetStateTensorPairCount(This,count)	\
    ( (This)->lpVtbl -> GetStateTensorPairCount(This,count) ) 

#define IWinMLStatefulStageOptions_GetStateTensorPair(This,pairIndex,inputIndex,outputIndex)	\
    ( (This)->lpVtbl -> GetStateTensorPair(This,pairIndex,inputIndex,outputIndex) ) 

#define IWinMLStatefulStageOptions_SetDraftTokenLimitHint(This,count)	\
    ( (This)->lpVtbl -> SetDraftTokenLimitHint(This,count) ) 

#define IWinMLStatefulStageOptions_GetDraftTokenLimitHint(This,count)	\
    ( (This)->lpVtbl -> GetDraftTokenLimitHint(This,count) ) 

#define IWinMLStatefulStageOptions_SetModelDraftPredictorEnabled(This,enabled)	\
    ( (This)->lpVtbl -> SetModelDraftPredictorEnabled(This,enabled) ) 

#define IWinMLStatefulStageOptions_GetModelDraftPredictorEnabled(This,enabled)	\
    ( (This)->lpVtbl -> GetModelDraftPredictorEnabled(This,enabled) ) 

#define IWinMLStatefulStageOptions_SetDraftPredictorPath(This,path)	\
    ( (This)->lpVtbl -> SetDraftPredictorPath(This,path) ) 

#define IWinMLStatefulStageOptions_GetDraftPredictorPath(This,path)	\
    ( (This)->lpVtbl -> GetDraftPredictorPath(This,path) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStatefulStageOptions_INTERFACE_DEFINED__ */


#ifndef __IWinMLCallerBoundStageOptions_INTERFACE_DEFINED__
#define __IWinMLCallerBoundStageOptions_INTERFACE_DEFINED__

/* interface IWinMLCallerBoundStageOptions */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLCallerBoundStageOptions;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("02016154-17f3-4562-8331-b95973a922ba")
    IWinMLCallerBoundStageOptions : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetAllTensorsCallerBound( 
            /* [in] */ BOOL value) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLCallerBoundStageOptionsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLCallerBoundStageOptions * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLCallerBoundStageOptions * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLCallerBoundStageOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLCallerBoundStageOptions, SetAllTensorsCallerBound)
        HRESULT ( STDMETHODCALLTYPE *SetAllTensorsCallerBound )( 
            IWinMLCallerBoundStageOptions * This,
            /* [in] */ BOOL value);
        
        END_INTERFACE
    } IWinMLCallerBoundStageOptionsVtbl;

    interface IWinMLCallerBoundStageOptions
    {
        CONST_VTBL struct IWinMLCallerBoundStageOptionsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLCallerBoundStageOptions_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLCallerBoundStageOptions_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLCallerBoundStageOptions_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLCallerBoundStageOptions_SetAllTensorsCallerBound(This,value)	\
    ( (This)->lpVtbl -> SetAllTensorsCallerBound(This,value) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLCallerBoundStageOptions_INTERFACE_DEFINED__ */


#ifndef __IWinMLPipeline_INTERFACE_DEFINED__
#define __IWinMLPipeline_INTERFACE_DEFINED__

/* interface IWinMLPipeline */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLPipeline;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("c22e40c2-4e8a-4403-bf98-a0d50ac099c9")
    IWinMLPipeline : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Run( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ResetExecutionState( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLPipelineVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLPipeline * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLPipeline * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLPipeline * This);
        
        DECLSPEC_XFGVIRT(IWinMLPipeline, Run)
        HRESULT ( STDMETHODCALLTYPE *Run )( 
            IWinMLPipeline * This);
        
        DECLSPEC_XFGVIRT(IWinMLPipeline, ResetExecutionState)
        HRESULT ( STDMETHODCALLTYPE *ResetExecutionState )( 
            IWinMLPipeline * This);
        
        END_INTERFACE
    } IWinMLPipelineVtbl;

    interface IWinMLPipeline
    {
        CONST_VTBL struct IWinMLPipelineVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLPipeline_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLPipeline_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLPipeline_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLPipeline_Run(This)	\
    ( (This)->lpVtbl -> Run(This) ) 

#define IWinMLPipeline_ResetExecutionState(This)	\
    ( (This)->lpVtbl -> ResetExecutionState(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLPipeline_INTERFACE_DEFINED__ */


#ifndef __IWinMLPipelineExecution_INTERFACE_DEFINED__
#define __IWinMLPipelineExecution_INTERFACE_DEFINED__

/* interface IWinMLPipelineExecution */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLPipelineExecution;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("7de077a2-60ac-4748-babd-e09b0fd008d6")
    IWinMLPipelineExecution : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetCapabilities( 
            /* [retval][out] */ WINML_PIPELINE_EXECUTION_CAPABILITIES *capabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Submit( 
            /* [unique][in] */ IWinMLFence *waitFence,
            /* [retval][out] */ IWinMLFence **completionFence) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLPipelineExecutionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLPipelineExecution * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLPipelineExecution * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLPipelineExecution * This);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineExecution, GetCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetCapabilities )( 
            IWinMLPipelineExecution * This,
            /* [retval][out] */ WINML_PIPELINE_EXECUTION_CAPABILITIES *capabilities);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineExecution, Submit)
        HRESULT ( STDMETHODCALLTYPE *Submit )( 
            IWinMLPipelineExecution * This,
            /* [unique][in] */ IWinMLFence *waitFence,
            /* [retval][out] */ IWinMLFence **completionFence);
        
        END_INTERFACE
    } IWinMLPipelineExecutionVtbl;

    interface IWinMLPipelineExecution
    {
        CONST_VTBL struct IWinMLPipelineExecutionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLPipelineExecution_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLPipelineExecution_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLPipelineExecution_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLPipelineExecution_GetCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetCapabilities(This,capabilities) ) 

#define IWinMLPipelineExecution_Submit(This,waitFence,completionFence)	\
    ( (This)->lpVtbl -> Submit(This,waitFence,completionFence) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLPipelineExecution_INTERFACE_DEFINED__ */


#ifndef __IWinMLPipelineIterationExecution_INTERFACE_DEFINED__
#define __IWinMLPipelineIterationExecution_INTERFACE_DEFINED__

/* interface IWinMLPipelineIterationExecution */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLPipelineIterationExecution;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("11a68236-b74b-47f7-a7c9-faf551792686")
    IWinMLPipelineIterationExecution : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SubmitIterations( 
            /* [in] */ UINT32 iterationCount,
            /* [unique][in] */ IWinMLFence *waitFence,
            /* [retval][out] */ IWinMLFence **completionFence) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLPipelineIterationExecutionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLPipelineIterationExecution * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLPipelineIterationExecution * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLPipelineIterationExecution * This);
        
        DECLSPEC_XFGVIRT(IWinMLPipelineIterationExecution, SubmitIterations)
        HRESULT ( STDMETHODCALLTYPE *SubmitIterations )( 
            IWinMLPipelineIterationExecution * This,
            /* [in] */ UINT32 iterationCount,
            /* [unique][in] */ IWinMLFence *waitFence,
            /* [retval][out] */ IWinMLFence **completionFence);
        
        END_INTERFACE
    } IWinMLPipelineIterationExecutionVtbl;

    interface IWinMLPipelineIterationExecution
    {
        CONST_VTBL struct IWinMLPipelineIterationExecutionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLPipelineIterationExecution_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLPipelineIterationExecution_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLPipelineIterationExecution_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLPipelineIterationExecution_SubmitIterations(This,iterationCount,waitFence,completionFence)	\
    ( (This)->lpVtbl -> SubmitIterations(This,iterationCount,waitFence,completionFence) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLPipelineIterationExecution_INTERFACE_DEFINED__ */


#ifndef __IWinMLFence_INTERFACE_DEFINED__
#define __IWinMLFence_INTERFACE_DEFINED__

/* interface IWinMLFence */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLFence;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("045746c4-bc82-4390-8886-aa5cf6ad1e0e")
    IWinMLFence : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Wait( 
            /* [in] */ UINT32 timeoutMilliseconds) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE IsComplete( 
            /* [retval][out] */ BOOL *complete) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetD3D12Fence( 
            /* [retval][out] */ IUnknown **fence) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCompletionValue( 
            /* [retval][out] */ UINT64 *value) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLFenceVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLFence * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLFence * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLFence * This);
        
        DECLSPEC_XFGVIRT(IWinMLFence, Wait)
        HRESULT ( STDMETHODCALLTYPE *Wait )( 
            IWinMLFence * This,
            /* [in] */ UINT32 timeoutMilliseconds);
        
        DECLSPEC_XFGVIRT(IWinMLFence, IsComplete)
        HRESULT ( STDMETHODCALLTYPE *IsComplete )( 
            IWinMLFence * This,
            /* [retval][out] */ BOOL *complete);
        
        DECLSPEC_XFGVIRT(IWinMLFence, GetD3D12Fence)
        HRESULT ( STDMETHODCALLTYPE *GetD3D12Fence )( 
            IWinMLFence * This,
            /* [retval][out] */ IUnknown **fence);
        
        DECLSPEC_XFGVIRT(IWinMLFence, GetCompletionValue)
        HRESULT ( STDMETHODCALLTYPE *GetCompletionValue )( 
            IWinMLFence * This,
            /* [retval][out] */ UINT64 *value);
        
        END_INTERFACE
    } IWinMLFenceVtbl;

    interface IWinMLFence
    {
        CONST_VTBL struct IWinMLFenceVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLFence_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLFence_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLFence_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLFence_Wait(This,timeoutMilliseconds)	\
    ( (This)->lpVtbl -> Wait(This,timeoutMilliseconds) ) 

#define IWinMLFence_IsComplete(This,complete)	\
    ( (This)->lpVtbl -> IsComplete(This,complete) ) 

#define IWinMLFence_GetD3D12Fence(This,fence)	\
    ( (This)->lpVtbl -> GetD3D12Fence(This,fence) ) 

#define IWinMLFence_GetCompletionValue(This,value)	\
    ( (This)->lpVtbl -> GetCompletionValue(This,value) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLFence_INTERFACE_DEFINED__ */


#ifndef __IWinMLExecutionTarget_INTERFACE_DEFINED__
#define __IWinMLExecutionTarget_INTERFACE_DEFINED__

/* interface IWinMLExecutionTarget */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLExecutionTarget;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("21a4ed3a-0ab3-441c-b9d8-f7d962001774")
    IWinMLExecutionTarget : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetKind( 
            /* [retval][out] */ WINML_EXECUTION_TARGET_KIND *kind) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLExecutionTargetVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLExecutionTarget * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLExecutionTarget * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLExecutionTarget * This);
        
        DECLSPEC_XFGVIRT(IWinMLExecutionTarget, GetKind)
        HRESULT ( STDMETHODCALLTYPE *GetKind )( 
            IWinMLExecutionTarget * This,
            /* [retval][out] */ WINML_EXECUTION_TARGET_KIND *kind);
        
        END_INTERFACE
    } IWinMLExecutionTargetVtbl;

    interface IWinMLExecutionTarget
    {
        CONST_VTBL struct IWinMLExecutionTargetVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLExecutionTarget_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLExecutionTarget_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLExecutionTarget_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLExecutionTarget_GetKind(This,kind)	\
    ( (This)->lpVtbl -> GetKind(This,kind) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLExecutionTarget_INTERFACE_DEFINED__ */


#ifndef __IWinMLD3D12ExecutionTarget_INTERFACE_DEFINED__
#define __IWinMLD3D12ExecutionTarget_INTERFACE_DEFINED__

/* interface IWinMLD3D12ExecutionTarget */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLD3D12ExecutionTarget;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("b243d097-07d0-4f3c-8519-370df6321e43")
    IWinMLD3D12ExecutionTarget : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetDevice( 
            /* [retval][out] */ IUnknown **d3d12Device) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCommandQueue( 
            /* [retval][out] */ IUnknown **d3d12CommandQueue) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateFence( 
            /* [in] */ IUnknown *d3d12Fence,
            /* [in] */ UINT64 completionValue,
            /* [retval][out] */ IWinMLFence **fence) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLD3D12ExecutionTargetVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLD3D12ExecutionTarget * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLD3D12ExecutionTarget * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLD3D12ExecutionTarget * This);
        
        DECLSPEC_XFGVIRT(IWinMLD3D12ExecutionTarget, GetDevice)
        HRESULT ( STDMETHODCALLTYPE *GetDevice )( 
            IWinMLD3D12ExecutionTarget * This,
            /* [retval][out] */ IUnknown **d3d12Device);
        
        DECLSPEC_XFGVIRT(IWinMLD3D12ExecutionTarget, GetCommandQueue)
        HRESULT ( STDMETHODCALLTYPE *GetCommandQueue )( 
            IWinMLD3D12ExecutionTarget * This,
            /* [retval][out] */ IUnknown **d3d12CommandQueue);
        
        DECLSPEC_XFGVIRT(IWinMLD3D12ExecutionTarget, CreateFence)
        HRESULT ( STDMETHODCALLTYPE *CreateFence )( 
            IWinMLD3D12ExecutionTarget * This,
            /* [in] */ IUnknown *d3d12Fence,
            /* [in] */ UINT64 completionValue,
            /* [retval][out] */ IWinMLFence **fence);
        
        END_INTERFACE
    } IWinMLD3D12ExecutionTargetVtbl;

    interface IWinMLD3D12ExecutionTarget
    {
        CONST_VTBL struct IWinMLD3D12ExecutionTargetVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLD3D12ExecutionTarget_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLD3D12ExecutionTarget_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLD3D12ExecutionTarget_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLD3D12ExecutionTarget_GetDevice(This,d3d12Device)	\
    ( (This)->lpVtbl -> GetDevice(This,d3d12Device) ) 

#define IWinMLD3D12ExecutionTarget_GetCommandQueue(This,d3d12CommandQueue)	\
    ( (This)->lpVtbl -> GetCommandQueue(This,d3d12CommandQueue) ) 

#define IWinMLD3D12ExecutionTarget_CreateFence(This,d3d12Fence,completionValue,fence)	\
    ( (This)->lpVtbl -> CreateFence(This,d3d12Fence,completionValue,fence) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLD3D12ExecutionTarget_INTERFACE_DEFINED__ */


#ifndef __IWinMLModelCompileOptions_INTERFACE_DEFINED__
#define __IWinMLModelCompileOptions_INTERFACE_DEFINED__

/* interface IWinMLModelCompileOptions */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelCompileOptions;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("8e5f1c07-4a2b-4d16-9c33-b7a4e2d95f80")
    IWinMLModelCompileOptions : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetCompiledModelForm( 
            /* [in] */ WINML_COMPILED_MODEL_FORM form) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCompiledModelForm( 
            /* [retval][out] */ WINML_COMPILED_MODEL_FORM *form) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelCompileOptionsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelCompileOptions * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelCompileOptions * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelCompileOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompileOptions, SetCompiledModelForm)
        HRESULT ( STDMETHODCALLTYPE *SetCompiledModelForm )( 
            IWinMLModelCompileOptions * This,
            /* [in] */ WINML_COMPILED_MODEL_FORM form);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompileOptions, GetCompiledModelForm)
        HRESULT ( STDMETHODCALLTYPE *GetCompiledModelForm )( 
            IWinMLModelCompileOptions * This,
            /* [retval][out] */ WINML_COMPILED_MODEL_FORM *form);
        
        END_INTERFACE
    } IWinMLModelCompileOptionsVtbl;

    interface IWinMLModelCompileOptions
    {
        CONST_VTBL struct IWinMLModelCompileOptionsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelCompileOptions_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelCompileOptions_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelCompileOptions_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelCompileOptions_SetCompiledModelForm(This,form)	\
    ( (This)->lpVtbl -> SetCompiledModelForm(This,form) ) 

#define IWinMLModelCompileOptions_GetCompiledModelForm(This,form)	\
    ( (This)->lpVtbl -> GetCompiledModelForm(This,form) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelCompileOptions_INTERFACE_DEFINED__ */


#ifndef __IWinMLOnnxSymbolicDimensionOverrides_INTERFACE_DEFINED__
#define __IWinMLOnnxSymbolicDimensionOverrides_INTERFACE_DEFINED__

/* interface IWinMLOnnxSymbolicDimensionOverrides */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLOnnxSymbolicDimensionOverrides;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("c117047b-3388-421a-b1ef-4afa36295859")
    IWinMLOnnxSymbolicDimensionOverrides : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetOverride( 
            /* [string][in] */ LPCWSTR name,
            /* [in] */ INT64 extent) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE RemoveOverride( 
            /* [string][in] */ LPCWSTR name) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ClearOverrides( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE TryGetOverride( 
            /* [string][in] */ LPCWSTR name,
            /* [out] */ INT64 *extent) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOverrideCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOverrideAt( 
            /* [in] */ UINT32 index,
            /* [in] */ UINT32 nameCapacity,
            /* [size_is][out] */ LPWSTR name,
            /* [out] */ UINT32 *nameLength,
            /* [out] */ INT64 *extent) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLOnnxSymbolicDimensionOverridesVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLOnnxSymbolicDimensionOverrides * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLOnnxSymbolicDimensionOverrides * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLOnnxSymbolicDimensionOverrides * This);
        
        DECLSPEC_XFGVIRT(IWinMLOnnxSymbolicDimensionOverrides, SetOverride)
        HRESULT ( STDMETHODCALLTYPE *SetOverride )( 
            IWinMLOnnxSymbolicDimensionOverrides * This,
            /* [string][in] */ LPCWSTR name,
            /* [in] */ INT64 extent);
        
        DECLSPEC_XFGVIRT(IWinMLOnnxSymbolicDimensionOverrides, RemoveOverride)
        HRESULT ( STDMETHODCALLTYPE *RemoveOverride )( 
            IWinMLOnnxSymbolicDimensionOverrides * This,
            /* [string][in] */ LPCWSTR name);
        
        DECLSPEC_XFGVIRT(IWinMLOnnxSymbolicDimensionOverrides, ClearOverrides)
        HRESULT ( STDMETHODCALLTYPE *ClearOverrides )( 
            IWinMLOnnxSymbolicDimensionOverrides * This);
        
        DECLSPEC_XFGVIRT(IWinMLOnnxSymbolicDimensionOverrides, TryGetOverride)
        HRESULT ( STDMETHODCALLTYPE *TryGetOverride )( 
            IWinMLOnnxSymbolicDimensionOverrides * This,
            /* [string][in] */ LPCWSTR name,
            /* [out] */ INT64 *extent);
        
        DECLSPEC_XFGVIRT(IWinMLOnnxSymbolicDimensionOverrides, GetOverrideCount)
        HRESULT ( STDMETHODCALLTYPE *GetOverrideCount )( 
            IWinMLOnnxSymbolicDimensionOverrides * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLOnnxSymbolicDimensionOverrides, GetOverrideAt)
        HRESULT ( STDMETHODCALLTYPE *GetOverrideAt )( 
            IWinMLOnnxSymbolicDimensionOverrides * This,
            /* [in] */ UINT32 index,
            /* [in] */ UINT32 nameCapacity,
            /* [size_is][out] */ LPWSTR name,
            /* [out] */ UINT32 *nameLength,
            /* [out] */ INT64 *extent);
        
        END_INTERFACE
    } IWinMLOnnxSymbolicDimensionOverridesVtbl;

    interface IWinMLOnnxSymbolicDimensionOverrides
    {
        CONST_VTBL struct IWinMLOnnxSymbolicDimensionOverridesVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLOnnxSymbolicDimensionOverrides_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLOnnxSymbolicDimensionOverrides_SetOverride(This,name,extent)	\
    ( (This)->lpVtbl -> SetOverride(This,name,extent) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_RemoveOverride(This,name)	\
    ( (This)->lpVtbl -> RemoveOverride(This,name) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_ClearOverrides(This)	\
    ( (This)->lpVtbl -> ClearOverrides(This) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_TryGetOverride(This,name,extent)	\
    ( (This)->lpVtbl -> TryGetOverride(This,name,extent) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_GetOverrideCount(This,count)	\
    ( (This)->lpVtbl -> GetOverrideCount(This,count) ) 

#define IWinMLOnnxSymbolicDimensionOverrides_GetOverrideAt(This,index,nameCapacity,name,nameLength,extent)	\
    ( (This)->lpVtbl -> GetOverrideAt(This,index,nameCapacity,name,nameLength,extent) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLOnnxSymbolicDimensionOverrides_INTERFACE_DEFINED__ */


#ifndef __IWinMLModelCompiler_INTERFACE_DEFINED__
#define __IWinMLModelCompiler_INTERFACE_DEFINED__

/* interface IWinMLModelCompiler */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelCompiler;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("906a0175-188e-403f-a0ef-5caa0692db9e")
    IWinMLModelCompiler : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CompileToFile( 
            /* [in] */ IWinMLModel *model,
            /* [string][in] */ LPCWSTR artifactPath,
            /* [string][unique][in] */ LPCWSTR externalWeightsPath) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CompileToSink( 
            /* [in] */ IWinMLModel *model,
            /* [in] */ IWinMLCompileOutputSink *sink) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CompileToFileWithOptions( 
            /* [in] */ IWinMLModel *model,
            /* [string][in] */ LPCWSTR artifactPath,
            /* [string][unique][in] */ LPCWSTR externalWeightsPath,
            /* [unique][in] */ IWinMLModelCompileOptions *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CompileToSinkWithOptions( 
            /* [in] */ IWinMLModel *model,
            /* [in] */ IWinMLCompileOutputSink *sink,
            /* [unique][in] */ IWinMLModelCompileOptions *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE IsCompiledModelFormSupported( 
            /* [in] */ WINML_COMPILED_MODEL_FORM form,
            /* [retval][out] */ BOOL *supported) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateCompileOptions( 
            /* [retval][out] */ IWinMLModelCompileOptions **options) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelCompilerVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelCompiler * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelCompiler * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelCompiler * This);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompiler, CompileToFile)
        HRESULT ( STDMETHODCALLTYPE *CompileToFile )( 
            IWinMLModelCompiler * This,
            /* [in] */ IWinMLModel *model,
            /* [string][in] */ LPCWSTR artifactPath,
            /* [string][unique][in] */ LPCWSTR externalWeightsPath);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompiler, CompileToSink)
        HRESULT ( STDMETHODCALLTYPE *CompileToSink )( 
            IWinMLModelCompiler * This,
            /* [in] */ IWinMLModel *model,
            /* [in] */ IWinMLCompileOutputSink *sink);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompiler, CompileToFileWithOptions)
        HRESULT ( STDMETHODCALLTYPE *CompileToFileWithOptions )( 
            IWinMLModelCompiler * This,
            /* [in] */ IWinMLModel *model,
            /* [string][in] */ LPCWSTR artifactPath,
            /* [string][unique][in] */ LPCWSTR externalWeightsPath,
            /* [unique][in] */ IWinMLModelCompileOptions *options);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompiler, CompileToSinkWithOptions)
        HRESULT ( STDMETHODCALLTYPE *CompileToSinkWithOptions )( 
            IWinMLModelCompiler * This,
            /* [in] */ IWinMLModel *model,
            /* [in] */ IWinMLCompileOutputSink *sink,
            /* [unique][in] */ IWinMLModelCompileOptions *options);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompiler, IsCompiledModelFormSupported)
        HRESULT ( STDMETHODCALLTYPE *IsCompiledModelFormSupported )( 
            IWinMLModelCompiler * This,
            /* [in] */ WINML_COMPILED_MODEL_FORM form,
            /* [retval][out] */ BOOL *supported);
        
        DECLSPEC_XFGVIRT(IWinMLModelCompiler, CreateCompileOptions)
        HRESULT ( STDMETHODCALLTYPE *CreateCompileOptions )( 
            IWinMLModelCompiler * This,
            /* [retval][out] */ IWinMLModelCompileOptions **options);
        
        END_INTERFACE
    } IWinMLModelCompilerVtbl;

    interface IWinMLModelCompiler
    {
        CONST_VTBL struct IWinMLModelCompilerVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelCompiler_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelCompiler_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelCompiler_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelCompiler_CompileToFile(This,model,artifactPath,externalWeightsPath)	\
    ( (This)->lpVtbl -> CompileToFile(This,model,artifactPath,externalWeightsPath) ) 

#define IWinMLModelCompiler_CompileToSink(This,model,sink)	\
    ( (This)->lpVtbl -> CompileToSink(This,model,sink) ) 

#define IWinMLModelCompiler_CompileToFileWithOptions(This,model,artifactPath,externalWeightsPath,options)	\
    ( (This)->lpVtbl -> CompileToFileWithOptions(This,model,artifactPath,externalWeightsPath,options) ) 

#define IWinMLModelCompiler_CompileToSinkWithOptions(This,model,sink,options)	\
    ( (This)->lpVtbl -> CompileToSinkWithOptions(This,model,sink,options) ) 

#define IWinMLModelCompiler_IsCompiledModelFormSupported(This,form,supported)	\
    ( (This)->lpVtbl -> IsCompiledModelFormSupported(This,form,supported) ) 

#define IWinMLModelCompiler_CreateCompileOptions(This,options)	\
    ( (This)->lpVtbl -> CreateCompileOptions(This,options) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelCompiler_INTERFACE_DEFINED__ */


#ifndef __IWinMLResourceMapReader_INTERFACE_DEFINED__
#define __IWinMLResourceMapReader_INTERFACE_DEFINED__

/* interface IWinMLResourceMapReader */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLResourceMapReader;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("b188cc3d-b051-453b-8651-ddeef3512a47")
    IWinMLResourceMapReader : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetKey( 
            /* [in] */ UINT32 index,
            /* [out] */ const CHAR **key,
            /* [out] */ UINT32 *keyLength) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDescriptor( 
            /* [string][in] */ const CHAR *key,
            /* [retval][out] */ WINML_RESOURCE_DESCRIPTOR *descriptor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetData( 
            /* [string][in] */ const CHAR *key,
            /* [out] */ const BYTE **data,
            /* [out] */ UINT64 *byteSize) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLResourceMapReaderVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLResourceMapReader * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLResourceMapReader * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLResourceMapReader * This);
        
        DECLSPEC_XFGVIRT(IWinMLResourceMapReader, GetCount)
        HRESULT ( STDMETHODCALLTYPE *GetCount )( 
            IWinMLResourceMapReader * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLResourceMapReader, GetKey)
        HRESULT ( STDMETHODCALLTYPE *GetKey )( 
            IWinMLResourceMapReader * This,
            /* [in] */ UINT32 index,
            /* [out] */ const CHAR **key,
            /* [out] */ UINT32 *keyLength);
        
        DECLSPEC_XFGVIRT(IWinMLResourceMapReader, GetDescriptor)
        HRESULT ( STDMETHODCALLTYPE *GetDescriptor )( 
            IWinMLResourceMapReader * This,
            /* [string][in] */ const CHAR *key,
            /* [retval][out] */ WINML_RESOURCE_DESCRIPTOR *descriptor);
        
        DECLSPEC_XFGVIRT(IWinMLResourceMapReader, GetData)
        HRESULT ( STDMETHODCALLTYPE *GetData )( 
            IWinMLResourceMapReader * This,
            /* [string][in] */ const CHAR *key,
            /* [out] */ const BYTE **data,
            /* [out] */ UINT64 *byteSize);
        
        END_INTERFACE
    } IWinMLResourceMapReaderVtbl;

    interface IWinMLResourceMapReader
    {
        CONST_VTBL struct IWinMLResourceMapReaderVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLResourceMapReader_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLResourceMapReader_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLResourceMapReader_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLResourceMapReader_GetCount(This,count)	\
    ( (This)->lpVtbl -> GetCount(This,count) ) 

#define IWinMLResourceMapReader_GetKey(This,index,key,keyLength)	\
    ( (This)->lpVtbl -> GetKey(This,index,key,keyLength) ) 

#define IWinMLResourceMapReader_GetDescriptor(This,key,descriptor)	\
    ( (This)->lpVtbl -> GetDescriptor(This,key,descriptor) ) 

#define IWinMLResourceMapReader_GetData(This,key,data,byteSize)	\
    ( (This)->lpVtbl -> GetData(This,key,data,byteSize) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLResourceMapReader_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0024 */
/* [local] */ 

typedef struct WINML_RESOURCE_CONTENT_DIGEST
    {
    BYTE bytes[ 32 ];
    } 	WINML_RESOURCE_CONTENT_DIGEST;



extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0024_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0024_v0_0_s_ifspec;

#ifndef __IWinMLStreamingResourceMapReader_INTERFACE_DEFINED__
#define __IWinMLStreamingResourceMapReader_INTERFACE_DEFINED__

/* interface IWinMLStreamingResourceMapReader */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStreamingResourceMapReader;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("35c88c22-4eb8-4f20-a9f2-f235d5aa8343")
    IWinMLStreamingResourceMapReader : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetContentDigest( 
            /* [string][in] */ const CHAR *key,
            /* [out] */ WINML_RESOURCE_CONTENT_DIGEST *digest) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE AcquireData( 
            /* [string][in] */ const CHAR *key,
            /* [out] */ const BYTE **data,
            /* [out] */ UINT64 *byteSize,
            /* [out] */ IUnknown **lifetimeKeepAlive) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStreamingResourceMapReaderVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStreamingResourceMapReader * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStreamingResourceMapReader * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStreamingResourceMapReader * This);
        
        DECLSPEC_XFGVIRT(IWinMLStreamingResourceMapReader, GetContentDigest)
        HRESULT ( STDMETHODCALLTYPE *GetContentDigest )( 
            IWinMLStreamingResourceMapReader * This,
            /* [string][in] */ const CHAR *key,
            /* [out] */ WINML_RESOURCE_CONTENT_DIGEST *digest);
        
        DECLSPEC_XFGVIRT(IWinMLStreamingResourceMapReader, AcquireData)
        HRESULT ( STDMETHODCALLTYPE *AcquireData )( 
            IWinMLStreamingResourceMapReader * This,
            /* [string][in] */ const CHAR *key,
            /* [out] */ const BYTE **data,
            /* [out] */ UINT64 *byteSize,
            /* [out] */ IUnknown **lifetimeKeepAlive);
        
        END_INTERFACE
    } IWinMLStreamingResourceMapReaderVtbl;

    interface IWinMLStreamingResourceMapReader
    {
        CONST_VTBL struct IWinMLStreamingResourceMapReaderVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStreamingResourceMapReader_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStreamingResourceMapReader_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStreamingResourceMapReader_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStreamingResourceMapReader_GetContentDigest(This,key,digest)	\
    ( (This)->lpVtbl -> GetContentDigest(This,key,digest) ) 

#define IWinMLStreamingResourceMapReader_AcquireData(This,key,data,byteSize,lifetimeKeepAlive)	\
    ( (This)->lpVtbl -> AcquireData(This,key,data,byteSize,lifetimeKeepAlive) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStreamingResourceMapReader_INTERFACE_DEFINED__ */


#ifndef __IWinMLCompileOutputSink_INTERFACE_DEFINED__
#define __IWinMLCompileOutputSink_INTERFACE_DEFINED__

/* interface IWinMLCompileOutputSink */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLCompileOutputSink;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("97c93853-b0d8-4afa-974f-518a3c21ade2")
    IWinMLCompileOutputSink : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE WriteArtifactBytes( 
            /* [size_is][in] */ const BYTE *data,
            /* [in] */ UINT64 byteCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE BeginResource( 
            /* [string][in] */ const CHAR *key,
            /* [in] */ const WINML_RESOURCE_DESCRIPTOR *descriptor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE WriteResourceBytes( 
            /* [string][in] */ const CHAR *key,
            /* [size_is][in] */ const BYTE *data,
            /* [in] */ UINT64 byteCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE EndResource( 
            /* [string][in] */ const CHAR *key) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLCompileOutputSinkVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLCompileOutputSink * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLCompileOutputSink * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLCompileOutputSink * This);
        
        DECLSPEC_XFGVIRT(IWinMLCompileOutputSink, WriteArtifactBytes)
        HRESULT ( STDMETHODCALLTYPE *WriteArtifactBytes )( 
            IWinMLCompileOutputSink * This,
            /* [size_is][in] */ const BYTE *data,
            /* [in] */ UINT64 byteCount);
        
        DECLSPEC_XFGVIRT(IWinMLCompileOutputSink, BeginResource)
        HRESULT ( STDMETHODCALLTYPE *BeginResource )( 
            IWinMLCompileOutputSink * This,
            /* [string][in] */ const CHAR *key,
            /* [in] */ const WINML_RESOURCE_DESCRIPTOR *descriptor);
        
        DECLSPEC_XFGVIRT(IWinMLCompileOutputSink, WriteResourceBytes)
        HRESULT ( STDMETHODCALLTYPE *WriteResourceBytes )( 
            IWinMLCompileOutputSink * This,
            /* [string][in] */ const CHAR *key,
            /* [size_is][in] */ const BYTE *data,
            /* [in] */ UINT64 byteCount);
        
        DECLSPEC_XFGVIRT(IWinMLCompileOutputSink, EndResource)
        HRESULT ( STDMETHODCALLTYPE *EndResource )( 
            IWinMLCompileOutputSink * This,
            /* [string][in] */ const CHAR *key);
        
        END_INTERFACE
    } IWinMLCompileOutputSinkVtbl;

    interface IWinMLCompileOutputSink
    {
        CONST_VTBL struct IWinMLCompileOutputSinkVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLCompileOutputSink_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLCompileOutputSink_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLCompileOutputSink_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLCompileOutputSink_WriteArtifactBytes(This,data,byteCount)	\
    ( (This)->lpVtbl -> WriteArtifactBytes(This,data,byteCount) ) 

#define IWinMLCompileOutputSink_BeginResource(This,key,descriptor)	\
    ( (This)->lpVtbl -> BeginResource(This,key,descriptor) ) 

#define IWinMLCompileOutputSink_WriteResourceBytes(This,key,data,byteCount)	\
    ( (This)->lpVtbl -> WriteResourceBytes(This,key,data,byteCount) ) 

#define IWinMLCompileOutputSink_EndResource(This,key)	\
    ( (This)->lpVtbl -> EndResource(This,key) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLCompileOutputSink_INTERFACE_DEFINED__ */


#ifndef __IWinMLProcessor_INTERFACE_DEFINED__
#define __IWinMLProcessor_INTERFACE_DEFINED__

/* interface IWinMLProcessor */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLProcessor;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d4a3e8c1-5b72-4f90-a1d3-8c6e2f4a9b05")
    IWinMLProcessor : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetInputCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetInputTensorDesc( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputTensorDesc( 
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Execute( 
            /* [in] */ UINT32 inputCount,
            /* [size_is][in] */ IWinMLTensor **inputs,
            /* [in] */ UINT32 outputCount,
            /* [size_is][out][in] */ IWinMLTensor **outputs) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLProcessorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLProcessor * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLProcessor * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLProcessor * This);
        
        DECLSPEC_XFGVIRT(IWinMLProcessor, GetInputCount)
        HRESULT ( STDMETHODCALLTYPE *GetInputCount )( 
            IWinMLProcessor * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLProcessor, GetInputTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetInputTensorDesc )( 
            IWinMLProcessor * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc);
        
        DECLSPEC_XFGVIRT(IWinMLProcessor, GetOutputCount)
        HRESULT ( STDMETHODCALLTYPE *GetOutputCount )( 
            IWinMLProcessor * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLProcessor, GetOutputTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetOutputTensorDesc )( 
            IWinMLProcessor * This,
            /* [in] */ UINT32 index,
            /* [retval][out] */ WINML_TENSOR_DESC *desc);
        
        DECLSPEC_XFGVIRT(IWinMLProcessor, Execute)
        HRESULT ( STDMETHODCALLTYPE *Execute )( 
            IWinMLProcessor * This,
            /* [in] */ UINT32 inputCount,
            /* [size_is][in] */ IWinMLTensor **inputs,
            /* [in] */ UINT32 outputCount,
            /* [size_is][out][in] */ IWinMLTensor **outputs);
        
        END_INTERFACE
    } IWinMLProcessorVtbl;

    interface IWinMLProcessor
    {
        CONST_VTBL struct IWinMLProcessorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLProcessor_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLProcessor_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLProcessor_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLProcessor_GetInputCount(This,count)	\
    ( (This)->lpVtbl -> GetInputCount(This,count) ) 

#define IWinMLProcessor_GetInputTensorDesc(This,index,desc)	\
    ( (This)->lpVtbl -> GetInputTensorDesc(This,index,desc) ) 

#define IWinMLProcessor_GetOutputCount(This,count)	\
    ( (This)->lpVtbl -> GetOutputCount(This,count) ) 

#define IWinMLProcessor_GetOutputTensorDesc(This,index,desc)	\
    ( (This)->lpVtbl -> GetOutputTensorDesc(This,index,desc) ) 

#define IWinMLProcessor_Execute(This,inputCount,inputs,outputCount,outputs)	\
    ( (This)->lpVtbl -> Execute(This,inputCount,inputs,outputCount,outputs) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLProcessor_INTERFACE_DEFINED__ */


#ifndef __IWinMLD3D12Processor_INTERFACE_DEFINED__
#define __IWinMLD3D12Processor_INTERFACE_DEFINED__

/* interface IWinMLD3D12Processor */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLD3D12Processor;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("7448b45c-f02d-4dc1-b9fe-4891a1bc087d")
    IWinMLD3D12Processor : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE RecordCommands( 
            /* [in] */ IUnknown *commandList,
            /* [in] */ UINT32 inputCount,
            /* [size_is][in] */ IWinMLTensor **inputs,
            /* [in] */ UINT32 outputCount,
            /* [size_is][out][in] */ IWinMLTensor **outputs) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLD3D12ProcessorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLD3D12Processor * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLD3D12Processor * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLD3D12Processor * This);
        
        DECLSPEC_XFGVIRT(IWinMLD3D12Processor, RecordCommands)
        HRESULT ( STDMETHODCALLTYPE *RecordCommands )( 
            IWinMLD3D12Processor * This,
            /* [in] */ IUnknown *commandList,
            /* [in] */ UINT32 inputCount,
            /* [size_is][in] */ IWinMLTensor **inputs,
            /* [in] */ UINT32 outputCount,
            /* [size_is][out][in] */ IWinMLTensor **outputs);
        
        END_INTERFACE
    } IWinMLD3D12ProcessorVtbl;

    interface IWinMLD3D12Processor
    {
        CONST_VTBL struct IWinMLD3D12ProcessorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLD3D12Processor_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLD3D12Processor_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLD3D12Processor_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLD3D12Processor_RecordCommands(This,commandList,inputCount,inputs,outputCount,outputs)	\
    ( (This)->lpVtbl -> RecordCommands(This,commandList,inputCount,inputs,outputCount,outputs) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLD3D12Processor_INTERFACE_DEFINED__ */


#ifndef __IWinMLTensorProcessorFactory_INTERFACE_DEFINED__
#define __IWinMLTensorProcessorFactory_INTERFACE_DEFINED__

/* interface IWinMLTensorProcessorFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTensorProcessorFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("63d93c2c-0899-4da8-a480-080b0bd3aef8")
    IWinMLTensorProcessorFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateDecodeEmbedProcessor( 
            /* [in] */ UINT32 vocabularySize,
            /* [in] */ UINT32 hiddenSize,
            /* [in] */ UINT64 sequenceCapacity,
            /* [in] */ IWinMLTensor *hiddenOutput,
            /* [retval][out] */ IWinMLProcessor **processor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateDecodeSampleProcessor( 
            /* [in] */ UINT32 vocabularySize,
            /* [in] */ BOOL logitsAreFloat32,
            /* [in] */ IWinMLTensor *tokenRing,
            /* [in] */ IWinMLTensor *position,
            /* [in] */ IWinMLTensor *sequenceLength,
            /* [in] */ IWinMLTensor *observedToken,
            /* [retval][out] */ IWinMLProcessor **processor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateDecodeGreedyProcessor( 
            /* [in] */ UINT32 vocabularySize,
            /* [in] */ BOOL logitsAreFloat32,
            /* [in] */ IWinMLTensor *nextToken,
            /* [in] */ IWinMLTensor *position,
            /* [in] */ IWinMLTensor *stepState,
            /* [in] */ IWinMLTensor *observedToken,
            /* [retval][out] */ IWinMLProcessor **processor) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTensorProcessorFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTensorProcessorFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTensorProcessorFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTensorProcessorFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLTensorProcessorFactory, CreateDecodeEmbedProcessor)
        HRESULT ( STDMETHODCALLTYPE *CreateDecodeEmbedProcessor )( 
            IWinMLTensorProcessorFactory * This,
            /* [in] */ UINT32 vocabularySize,
            /* [in] */ UINT32 hiddenSize,
            /* [in] */ UINT64 sequenceCapacity,
            /* [in] */ IWinMLTensor *hiddenOutput,
            /* [retval][out] */ IWinMLProcessor **processor);
        
        DECLSPEC_XFGVIRT(IWinMLTensorProcessorFactory, CreateDecodeSampleProcessor)
        HRESULT ( STDMETHODCALLTYPE *CreateDecodeSampleProcessor )( 
            IWinMLTensorProcessorFactory * This,
            /* [in] */ UINT32 vocabularySize,
            /* [in] */ BOOL logitsAreFloat32,
            /* [in] */ IWinMLTensor *tokenRing,
            /* [in] */ IWinMLTensor *position,
            /* [in] */ IWinMLTensor *sequenceLength,
            /* [in] */ IWinMLTensor *observedToken,
            /* [retval][out] */ IWinMLProcessor **processor);
        
        DECLSPEC_XFGVIRT(IWinMLTensorProcessorFactory, CreateDecodeGreedyProcessor)
        HRESULT ( STDMETHODCALLTYPE *CreateDecodeGreedyProcessor )( 
            IWinMLTensorProcessorFactory * This,
            /* [in] */ UINT32 vocabularySize,
            /* [in] */ BOOL logitsAreFloat32,
            /* [in] */ IWinMLTensor *nextToken,
            /* [in] */ IWinMLTensor *position,
            /* [in] */ IWinMLTensor *stepState,
            /* [in] */ IWinMLTensor *observedToken,
            /* [retval][out] */ IWinMLProcessor **processor);
        
        END_INTERFACE
    } IWinMLTensorProcessorFactoryVtbl;

    interface IWinMLTensorProcessorFactory
    {
        CONST_VTBL struct IWinMLTensorProcessorFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTensorProcessorFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTensorProcessorFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTensorProcessorFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTensorProcessorFactory_CreateDecodeEmbedProcessor(This,vocabularySize,hiddenSize,sequenceCapacity,hiddenOutput,processor)	\
    ( (This)->lpVtbl -> CreateDecodeEmbedProcessor(This,vocabularySize,hiddenSize,sequenceCapacity,hiddenOutput,processor) ) 

#define IWinMLTensorProcessorFactory_CreateDecodeSampleProcessor(This,vocabularySize,logitsAreFloat32,tokenRing,position,sequenceLength,observedToken,processor)	\
    ( (This)->lpVtbl -> CreateDecodeSampleProcessor(This,vocabularySize,logitsAreFloat32,tokenRing,position,sequenceLength,observedToken,processor) ) 

#define IWinMLTensorProcessorFactory_CreateDecodeGreedyProcessor(This,vocabularySize,logitsAreFloat32,nextToken,position,stepState,observedToken,processor)	\
    ( (This)->lpVtbl -> CreateDecodeGreedyProcessor(This,vocabularySize,logitsAreFloat32,nextToken,position,stepState,observedToken,processor) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTensorProcessorFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLSequenceSegmentLayout_INTERFACE_DEFINED__
#define __IWinMLSequenceSegmentLayout_INTERFACE_DEFINED__

/* interface IWinMLSequenceSegmentLayout */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLSequenceSegmentLayout;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("2f5c4d18-7a63-4b9e-8c21-0d7e6a3f5b84")
    IWinMLSequenceSegmentLayout : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetEmbeddingRowCount( 
            /* [retval][out] */ UINT32 *rowCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPositionCount( 
            /* [retval][out] */ UINT32 *positionCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSequenceCellCount( 
            /* [retval][out] */ UINT32 *cellCount) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLSequenceSegmentLayoutVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLSequenceSegmentLayout * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLSequenceSegmentLayout * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLSequenceSegmentLayout * This);
        
        DECLSPEC_XFGVIRT(IWinMLSequenceSegmentLayout, GetEmbeddingRowCount)
        HRESULT ( STDMETHODCALLTYPE *GetEmbeddingRowCount )( 
            IWinMLSequenceSegmentLayout * This,
            /* [retval][out] */ UINT32 *rowCount);
        
        DECLSPEC_XFGVIRT(IWinMLSequenceSegmentLayout, GetPositionCount)
        HRESULT ( STDMETHODCALLTYPE *GetPositionCount )( 
            IWinMLSequenceSegmentLayout * This,
            /* [retval][out] */ UINT32 *positionCount);
        
        DECLSPEC_XFGVIRT(IWinMLSequenceSegmentLayout, GetSequenceCellCount)
        HRESULT ( STDMETHODCALLTYPE *GetSequenceCellCount )( 
            IWinMLSequenceSegmentLayout * This,
            /* [retval][out] */ UINT32 *cellCount);
        
        END_INTERFACE
    } IWinMLSequenceSegmentLayoutVtbl;

    interface IWinMLSequenceSegmentLayout
    {
        CONST_VTBL struct IWinMLSequenceSegmentLayoutVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLSequenceSegmentLayout_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLSequenceSegmentLayout_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLSequenceSegmentLayout_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLSequenceSegmentLayout_GetEmbeddingRowCount(This,rowCount)	\
    ( (This)->lpVtbl -> GetEmbeddingRowCount(This,rowCount) ) 

#define IWinMLSequenceSegmentLayout_GetPositionCount(This,positionCount)	\
    ( (This)->lpVtbl -> GetPositionCount(This,positionCount) ) 

#define IWinMLSequenceSegmentLayout_GetSequenceCellCount(This,cellCount)	\
    ( (This)->lpVtbl -> GetSequenceCellCount(This,cellCount) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLSequenceSegmentLayout_INTERFACE_DEFINED__ */


#ifndef __IWinMLMediaEncoder_INTERFACE_DEFINED__
#define __IWinMLMediaEncoder_INTERFACE_DEFINED__

/* interface IWinMLMediaEncoder */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLMediaEncoder;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("8b1e0a47-3d92-4f6c-b5a8-1c9f2e6d4073")
    IWinMLMediaEncoder : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetMediaTensorDesc( 
            /* [retval][out] */ WINML_TENSOR_DESC *desc) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetEmbeddingLength( 
            /* [retval][out] */ UINT32 *embeddingLength) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetEmbeddingDataType( 
            /* [retval][out] */ WINML_TENSOR_DATA_TYPE *dataType) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Encode( 
            /* [in] */ IWinMLTensor *media,
            /* [out][in] */ IWinMLTensor **embeddings,
            /* [out] */ IWinMLSequenceSegmentLayout **layout) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLMediaEncoderVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLMediaEncoder * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLMediaEncoder * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLMediaEncoder * This);
        
        DECLSPEC_XFGVIRT(IWinMLMediaEncoder, GetMediaTensorDesc)
        HRESULT ( STDMETHODCALLTYPE *GetMediaTensorDesc )( 
            IWinMLMediaEncoder * This,
            /* [retval][out] */ WINML_TENSOR_DESC *desc);
        
        DECLSPEC_XFGVIRT(IWinMLMediaEncoder, GetEmbeddingLength)
        HRESULT ( STDMETHODCALLTYPE *GetEmbeddingLength )( 
            IWinMLMediaEncoder * This,
            /* [retval][out] */ UINT32 *embeddingLength);
        
        DECLSPEC_XFGVIRT(IWinMLMediaEncoder, GetEmbeddingDataType)
        HRESULT ( STDMETHODCALLTYPE *GetEmbeddingDataType )( 
            IWinMLMediaEncoder * This,
            /* [retval][out] */ WINML_TENSOR_DATA_TYPE *dataType);
        
        DECLSPEC_XFGVIRT(IWinMLMediaEncoder, Encode)
        HRESULT ( STDMETHODCALLTYPE *Encode )( 
            IWinMLMediaEncoder * This,
            /* [in] */ IWinMLTensor *media,
            /* [out][in] */ IWinMLTensor **embeddings,
            /* [out] */ IWinMLSequenceSegmentLayout **layout);
        
        END_INTERFACE
    } IWinMLMediaEncoderVtbl;

    interface IWinMLMediaEncoder
    {
        CONST_VTBL struct IWinMLMediaEncoderVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLMediaEncoder_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLMediaEncoder_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLMediaEncoder_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLMediaEncoder_GetMediaTensorDesc(This,desc)	\
    ( (This)->lpVtbl -> GetMediaTensorDesc(This,desc) ) 

#define IWinMLMediaEncoder_GetEmbeddingLength(This,embeddingLength)	\
    ( (This)->lpVtbl -> GetEmbeddingLength(This,embeddingLength) ) 

#define IWinMLMediaEncoder_GetEmbeddingDataType(This,dataType)	\
    ( (This)->lpVtbl -> GetEmbeddingDataType(This,dataType) ) 

#define IWinMLMediaEncoder_Encode(This,media,embeddings,layout)	\
    ( (This)->lpVtbl -> Encode(This,media,embeddings,layout) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLMediaEncoder_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0031 */
/* [local] */ 

typedef struct WINML_SEGMENTED_SEQUENCE_CAPABILITIES
    {
    BOOL supportsEncoderFromFile;
    BOOL supportsEncoderFromPipeline;
    BOOL supportsEmbeddingInput;
    BOOL hasEmbeddingShape;
    UINT32 embeddingLength;
    WINML_TENSOR_DATA_TYPE embeddingDataType;
    } 	WINML_SEGMENTED_SEQUENCE_CAPABILITIES;



extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0031_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0031_v0_0_s_ifspec;

#ifndef __IWinMLSegmentedSequenceStage_INTERFACE_DEFINED__
#define __IWinMLSegmentedSequenceStage_INTERFACE_DEFINED__

/* interface IWinMLSegmentedSequenceStage */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLSegmentedSequenceStage;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("0a7f6b3c-91d4-4258-8e0b-5c2d3f7a9e16")
    IWinMLSegmentedSequenceStage : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetEmbeddingLength( 
            /* [retval][out] */ UINT32 *embeddingLength) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetEmbeddingDataType( 
            /* [retval][out] */ WINML_TENSOR_DATA_TYPE *dataType) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateMediaEncoderFromFile( 
            /* [string][in] */ LPCWSTR encoderPath,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [retval][out] */ IWinMLMediaEncoder **encoder) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE BindEmbeddingSegment( 
            /* [in] */ UINT32 inputIndex,
            /* [in] */ IWinMLTensor *embeddings,
            /* [in] */ IWinMLSequenceSegmentLayout *layout) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ClearEmbeddingSegment( 
            /* [in] */ UINT32 inputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateMediaEncoderFromPipeline( 
            /* [in] */ IWinMLPipeline *pipeline,
            /* [in] */ IWinMLStage *inputStage,
            /* [in] */ UINT32 inputIndex,
            /* [in] */ IWinMLStage *outputStage,
            /* [in] */ UINT32 outputIndex,
            /* [retval][out] */ IWinMLMediaEncoder **encoder) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCapabilities( 
            /* [retval][out] */ WINML_SEGMENTED_SEQUENCE_CAPABILITIES *capabilities) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLSegmentedSequenceStageVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLSegmentedSequenceStage * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLSegmentedSequenceStage * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLSegmentedSequenceStage * This);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, GetEmbeddingLength)
        HRESULT ( STDMETHODCALLTYPE *GetEmbeddingLength )( 
            IWinMLSegmentedSequenceStage * This,
            /* [retval][out] */ UINT32 *embeddingLength);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, GetEmbeddingDataType)
        HRESULT ( STDMETHODCALLTYPE *GetEmbeddingDataType )( 
            IWinMLSegmentedSequenceStage * This,
            /* [retval][out] */ WINML_TENSOR_DATA_TYPE *dataType);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, CreateMediaEncoderFromFile)
        HRESULT ( STDMETHODCALLTYPE *CreateMediaEncoderFromFile )( 
            IWinMLSegmentedSequenceStage * This,
            /* [string][in] */ LPCWSTR encoderPath,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [retval][out] */ IWinMLMediaEncoder **encoder);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, BindEmbeddingSegment)
        HRESULT ( STDMETHODCALLTYPE *BindEmbeddingSegment )( 
            IWinMLSegmentedSequenceStage * This,
            /* [in] */ UINT32 inputIndex,
            /* [in] */ IWinMLTensor *embeddings,
            /* [in] */ IWinMLSequenceSegmentLayout *layout);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, ClearEmbeddingSegment)
        HRESULT ( STDMETHODCALLTYPE *ClearEmbeddingSegment )( 
            IWinMLSegmentedSequenceStage * This,
            /* [in] */ UINT32 inputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, CreateMediaEncoderFromPipeline)
        HRESULT ( STDMETHODCALLTYPE *CreateMediaEncoderFromPipeline )( 
            IWinMLSegmentedSequenceStage * This,
            /* [in] */ IWinMLPipeline *pipeline,
            /* [in] */ IWinMLStage *inputStage,
            /* [in] */ UINT32 inputIndex,
            /* [in] */ IWinMLStage *outputStage,
            /* [in] */ UINT32 outputIndex,
            /* [retval][out] */ IWinMLMediaEncoder **encoder);
        
        DECLSPEC_XFGVIRT(IWinMLSegmentedSequenceStage, GetCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetCapabilities )( 
            IWinMLSegmentedSequenceStage * This,
            /* [retval][out] */ WINML_SEGMENTED_SEQUENCE_CAPABILITIES *capabilities);
        
        END_INTERFACE
    } IWinMLSegmentedSequenceStageVtbl;

    interface IWinMLSegmentedSequenceStage
    {
        CONST_VTBL struct IWinMLSegmentedSequenceStageVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLSegmentedSequenceStage_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLSegmentedSequenceStage_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLSegmentedSequenceStage_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLSegmentedSequenceStage_GetEmbeddingLength(This,embeddingLength)	\
    ( (This)->lpVtbl -> GetEmbeddingLength(This,embeddingLength) ) 

#define IWinMLSegmentedSequenceStage_GetEmbeddingDataType(This,dataType)	\
    ( (This)->lpVtbl -> GetEmbeddingDataType(This,dataType) ) 

#define IWinMLSegmentedSequenceStage_CreateMediaEncoderFromFile(This,encoderPath,target,encoder)	\
    ( (This)->lpVtbl -> CreateMediaEncoderFromFile(This,encoderPath,target,encoder) ) 

#define IWinMLSegmentedSequenceStage_BindEmbeddingSegment(This,inputIndex,embeddings,layout)	\
    ( (This)->lpVtbl -> BindEmbeddingSegment(This,inputIndex,embeddings,layout) ) 

#define IWinMLSegmentedSequenceStage_ClearEmbeddingSegment(This,inputIndex)	\
    ( (This)->lpVtbl -> ClearEmbeddingSegment(This,inputIndex) ) 

#define IWinMLSegmentedSequenceStage_CreateMediaEncoderFromPipeline(This,pipeline,inputStage,inputIndex,outputStage,outputIndex,encoder)	\
    ( (This)->lpVtbl -> CreateMediaEncoderFromPipeline(This,pipeline,inputStage,inputIndex,outputStage,outputIndex,encoder) ) 

#define IWinMLSegmentedSequenceStage_GetCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetCapabilities(This,capabilities) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLSegmentedSequenceStage_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLRuntime_0000_0032 */
/* [local] */ 

STDAPI WinMLCreateRuntime(
    _In_ REFIID riid,
    _COM_Outptr_ void** runtime
    );


extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0032_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLRuntime_0000_0032_v0_0_s_ifspec;

/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


