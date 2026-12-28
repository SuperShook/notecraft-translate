

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for C:\__w\1\s\src\runtime\WinMLTasks\idl\WinMLTextGenerationTask.idl:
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

#ifndef __WinMLTextGenerationTask_h__
#define __WinMLTextGenerationTask_h__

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

#ifndef __IWinMLTextGenerationTaskFactory_FWD_DEFINED__
#define __IWinMLTextGenerationTaskFactory_FWD_DEFINED__
typedef interface IWinMLTextGenerationTaskFactory IWinMLTextGenerationTaskFactory;

#endif 	/* __IWinMLTextGenerationTaskFactory_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationOptions_FWD_DEFINED__
#define __IWinMLTextGenerationOptions_FWD_DEFINED__
typedef interface IWinMLTextGenerationOptions IWinMLTextGenerationOptions;

#endif 	/* __IWinMLTextGenerationOptions_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationConfiguration_FWD_DEFINED__
#define __IWinMLTextGenerationConfiguration_FWD_DEFINED__
typedef interface IWinMLTextGenerationConfiguration IWinMLTextGenerationConfiguration;

#endif 	/* __IWinMLTextGenerationConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLModelTextGenerationConfiguration_FWD_DEFINED__
#define __IWinMLModelTextGenerationConfiguration_FWD_DEFINED__
typedef interface IWinMLModelTextGenerationConfiguration IWinMLModelTextGenerationConfiguration;

#endif 	/* __IWinMLModelTextGenerationConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationTask_FWD_DEFINED__
#define __IWinMLTextGenerationTask_FWD_DEFINED__
typedef interface IWinMLTextGenerationTask IWinMLTextGenerationTask;

#endif 	/* __IWinMLTextGenerationTask_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationSession_FWD_DEFINED__
#define __IWinMLTextGenerationSession_FWD_DEFINED__
typedef interface IWinMLTextGenerationSession IWinMLTextGenerationSession;

#endif 	/* __IWinMLTextGenerationSession_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationSequenceDisclosure_FWD_DEFINED__
#define __IWinMLTextGenerationSequenceDisclosure_FWD_DEFINED__
typedef interface IWinMLTextGenerationSequenceDisclosure IWinMLTextGenerationSequenceDisclosure;

#endif 	/* __IWinMLTextGenerationSequenceDisclosure_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationConstraintSession_FWD_DEFINED__
#define __IWinMLTextGenerationConstraintSession_FWD_DEFINED__
typedef interface IWinMLTextGenerationConstraintSession IWinMLTextGenerationConstraintSession;

#endif 	/* __IWinMLTextGenerationConstraintSession_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationConstraintContinuation_FWD_DEFINED__
#define __IWinMLTextGenerationConstraintContinuation_FWD_DEFINED__
typedef interface IWinMLTextGenerationConstraintContinuation IWinMLTextGenerationConstraintContinuation;

#endif 	/* __IWinMLTextGenerationConstraintContinuation_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationPullStream_FWD_DEFINED__
#define __IWinMLTextGenerationPullStream_FWD_DEFINED__
typedef interface IWinMLTextGenerationPullStream IWinMLTextGenerationPullStream;

#endif 	/* __IWinMLTextGenerationPullStream_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationResult_FWD_DEFINED__
#define __IWinMLTextGenerationResult_FWD_DEFINED__
typedef interface IWinMLTextGenerationResult IWinMLTextGenerationResult;

#endif 	/* __IWinMLTextGenerationResult_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationSpeculativeConfiguration_FWD_DEFINED__
#define __IWinMLTextGenerationSpeculativeConfiguration_FWD_DEFINED__
typedef interface IWinMLTextGenerationSpeculativeConfiguration IWinMLTextGenerationSpeculativeConfiguration;

#endif 	/* __IWinMLTextGenerationSpeculativeConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationSpeculativeSupport_FWD_DEFINED__
#define __IWinMLTextGenerationSpeculativeSupport_FWD_DEFINED__
typedef interface IWinMLTextGenerationSpeculativeSupport IWinMLTextGenerationSpeculativeSupport;

#endif 	/* __IWinMLTextGenerationSpeculativeSupport_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationSpeculativeResult_FWD_DEFINED__
#define __IWinMLTextGenerationSpeculativeResult_FWD_DEFINED__
typedef interface IWinMLTextGenerationSpeculativeResult IWinMLTextGenerationSpeculativeResult;

#endif 	/* __IWinMLTextGenerationSpeculativeResult_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationWatermarkConfiguration_FWD_DEFINED__
#define __IWinMLTextGenerationWatermarkConfiguration_FWD_DEFINED__
typedef interface IWinMLTextGenerationWatermarkConfiguration IWinMLTextGenerationWatermarkConfiguration;

#endif 	/* __IWinMLTextGenerationWatermarkConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationWatermarkResult_FWD_DEFINED__
#define __IWinMLTextGenerationWatermarkResult_FWD_DEFINED__
typedef interface IWinMLTextGenerationWatermarkResult IWinMLTextGenerationWatermarkResult;

#endif 	/* __IWinMLTextGenerationWatermarkResult_FWD_DEFINED__ */


#ifndef __IWinMLTextGenerationWatermarkDetector_FWD_DEFINED__
#define __IWinMLTextGenerationWatermarkDetector_FWD_DEFINED__
typedef interface IWinMLTextGenerationWatermarkDetector IWinMLTextGenerationWatermarkDetector;

#endif 	/* __IWinMLTextGenerationWatermarkDetector_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLRuntime.h"
#include "WinMLTokenizer.h"
#include "WinMLConversation.h"
#include "WinMLTasksRuntime.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0000 */
/* [local] */ 

#include <WinMLRuntime.h>
#include <WinMLTokenizer.h>
#include <WinMLConversation.h>
#include <WinMLTasksRuntime.h>
























typedef 
enum WINML_TEXT_GENERATION_OUTPUT_KIND
    {
        WINML_TEXT_GENERATION_OUTPUT_KIND_LOGITS	= 0,
        WINML_TEXT_GENERATION_OUTPUT_KIND_SAMPLED_TOKEN	= 1
    } 	WINML_TEXT_GENERATION_OUTPUT_KIND;

typedef 
enum WINML_TEXT_GENERATION_DECODE_INPUT_MODE
    {
        WINML_TEXT_GENERATION_DECODE_INPUT_MODE_CALLER_BOUND	= 0,
        WINML_TEXT_GENERATION_DECODE_INPUT_MODE_PIPELINE_FEEDBACK	= 1
    } 	WINML_TEXT_GENERATION_DECODE_INPUT_MODE;

typedef 
enum WINML_TEXT_GENERATION_PIPELINE_PHASE
    {
        WINML_TEXT_GENERATION_PIPELINE_PHASE_UNIFIED	= 0,
        WINML_TEXT_GENERATION_PIPELINE_PHASE_PREFILL	= 1,
        WINML_TEXT_GENERATION_PIPELINE_PHASE_DECODE	= 2
    } 	WINML_TEXT_GENERATION_PIPELINE_PHASE;

typedef 
enum WINML_TEXT_GENERATION_CONFIGURATION_MODE
    {
        WINML_TEXT_GENERATION_CONFIGURATION_MODE_UNIFIED	= 0,
        WINML_TEXT_GENERATION_CONFIGURATION_MODE_PREFILL_DECODE	= 1
    } 	WINML_TEXT_GENERATION_CONFIGURATION_MODE;

typedef 
enum WINML_TEXT_GENERATION_EXECUTION_PROFILE
    {
        WINML_TEXT_GENERATION_EXECUTION_PROFILE_SINGLE_PIPELINE	= 0,
        WINML_TEXT_GENERATION_EXECUTION_PROFILE_PREFILL_DECODE_CALLER_BOUND	= 1,
        WINML_TEXT_GENERATION_EXECUTION_PROFILE_PREFILL_DECODE_PIPELINE_FEEDBACK	= 2
    } 	WINML_TEXT_GENERATION_EXECUTION_PROFILE;

typedef 
enum WINML_TEXT_GENERATION_SESSION_STATE
    {
        WINML_TEXT_GENERATION_SESSION_STATE_EMPTY	= 0,
        WINML_TEXT_GENERATION_SESSION_STATE_READY	= 1,
        WINML_TEXT_GENERATION_SESSION_STATE_ACTIVE	= 2,
        WINML_TEXT_GENERATION_SESSION_STATE_RESET_REQUIRED	= 3,
        WINML_TEXT_GENERATION_SESSION_STATE_CLOSED	= 4
    } 	WINML_TEXT_GENERATION_SESSION_STATE;

typedef 
enum WINML_TEXT_GENERATION_FINISH_REASON
    {
        WINML_TEXT_GENERATION_FINISH_REASON_EOS_TOKEN	= 0,
        WINML_TEXT_GENERATION_FINISH_REASON_STOP_TOKEN	= 1,
        WINML_TEXT_GENERATION_FINISH_REASON_MAX_TOKENS	= 2,
        WINML_TEXT_GENERATION_FINISH_REASON_SEQUENCE_CAPACITY	= 3,
        WINML_TEXT_GENERATION_FINISH_REASON_CANCELED	= 4,
        WINML_TEXT_GENERATION_FINISH_REASON_ERROR	= 5
    } 	WINML_TEXT_GENERATION_FINISH_REASON;

typedef 
enum WINML_TEXT_GENERATION_READ_STATUS
    {
        WINML_TEXT_GENERATION_READ_STATUS_UPDATE	= 0,
        WINML_TEXT_GENERATION_READ_STATUS_COMPLETED	= 1
    } 	WINML_TEXT_GENERATION_READ_STATUS;

typedef 
enum WINML_TEXT_GENERATION_OPTION_FIELDS
    {
        WINML_TEXT_GENERATION_OPTION_FIELD_FLAG_NONE	= 0,
        WINML_TEXT_GENERATION_OPTION_FIELD_MAX_NEW_TOKENS	= 0x1,
        WINML_TEXT_GENERATION_OPTION_FIELD_TEMPERATURE	= 0x2,
        WINML_TEXT_GENERATION_OPTION_FIELD_TOP_K	= 0x4,
        WINML_TEXT_GENERATION_OPTION_FIELD_TOP_P	= 0x8,
        WINML_TEXT_GENERATION_OPTION_FIELD_MIN_P	= 0x10,
        WINML_TEXT_GENERATION_OPTION_FIELD_REPETITION_PENALTY	= 0x20,
        WINML_TEXT_GENERATION_OPTION_FIELD_REPETITION_PENALTY_WINDOW	= 0x40,
        WINML_TEXT_GENERATION_OPTION_FIELD_PRESENCE_PENALTY	= 0x80,
        WINML_TEXT_GENERATION_OPTION_FIELD_FREQUENCY_PENALTY	= 0x100,
        WINML_TEXT_GENERATION_OPTION_FIELD_SEED	= 0x200,
        WINML_TEXT_GENERATION_OPTION_FIELD_WATERMARK_MODE	= 0x400,
        WINML_TEXT_GENERATION_OPTION_FIELD_ALL	= 0x7ff
    } 	WINML_TEXT_GENERATION_OPTION_FIELDS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_TEXT_GENERATION_OPTION_FIELDS);
typedef 
enum WINML_TEXT_GENERATION_WATERMARK_MODE
    {
        WINML_TEXT_GENERATION_WATERMARK_MODE_DEFAULT	= 0,
        WINML_TEXT_GENERATION_WATERMARK_MODE_DISABLED	= 1
    } 	WINML_TEXT_GENERATION_WATERMARK_MODE;

typedef struct WINML_TEXT_GENERATION_OPTIONS
    {
    WINML_TEXT_GENERATION_OPTION_FIELDS presentFields;
    UINT32 maxNewTokens;
    float temperature;
    UINT32 topK;
    float topP;
    float minP;
    float repetitionPenalty;
    UINT32 repetitionPenaltyWindow;
    float presencePenalty;
    float frequencyPenalty;
    UINT64 seed;
    WINML_TEXT_GENERATION_WATERMARK_MODE watermarkMode;
    } 	WINML_TEXT_GENERATION_OPTIONS;

typedef 
enum WINML_TEXT_GENERATION_EOS_POLICY
    {
        WINML_TEXT_GENERATION_EOS_POLICY_TOKENIZER_DEFAULT	= 0,
        WINML_TEXT_GENERATION_EOS_POLICY_EXPLICIT	= 1
    } 	WINML_TEXT_GENERATION_EOS_POLICY;

typedef 
enum WINML_TEXT_GENERATION_SEQUENCE_DISCLOSURE
    {
        WINML_TEXT_GENERATION_SEQUENCE_DISCLOSURE_NONE	= 0,
        WINML_TEXT_GENERATION_SEQUENCE_DISCLOSURE_RETAINED	= 1,
        WINML_TEXT_GENERATION_SEQUENCE_DISCLOSURE_UNUSABLE	= 2
    } 	WINML_TEXT_GENERATION_SEQUENCE_DISCLOSURE;

typedef struct WINML_TEXT_GENERATION_SEQUENCE_STATE
    {
    WINML_TEXT_GENERATION_SEQUENCE_DISCLOSURE disclosure;
    WINML_TEXT_GENERATION_SESSION_STATE sessionState;
    UINT64 evaluatedTokenCount;
    UINT32 retainedTokenCount;
    } 	WINML_TEXT_GENERATION_SEQUENCE_STATE;

typedef struct WINML_TEXT_GENERATION_CAPABILITIES
    {
    WINML_TEXT_GENERATION_EXECUTION_PROFILE executionProfile;
    WINML_TEXT_GENERATION_OUTPUT_KIND outputKind;
    BOOL supportsContinuation;
    BOOL supportsConstraints;
    BOOL supportsSegmentedPrompts;
    BOOL supportsEmbeddingSegments;
    BOOL supportsConstrainedContinuation;
    BOOL supportsConstrainedEmbeddingSegments;
    WINML_TEXT_GENERATION_SEQUENCE_STATE sequenceState;
    } 	WINML_TEXT_GENERATION_CAPABILITIES;

typedef 
enum WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS
    {
        WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS_NONE	= 0,
        WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS_COMPILED_PROGRAM_DIRECTORY	= 0x1,
        WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS_DRAFT_MODEL	= 0x2,
        WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS_COMPILED_PROGRAM_STORAGE	= 0x4,
        WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS_PREFILL_PROFILE	= 0x8
    } 	WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS);
typedef 
enum WINML_TEXT_GENERATION_PREFILL_PROFILE
    {
        WINML_TEXT_GENERATION_PREFILL_PROFILE_DEFAULT	= 0,
        WINML_TEXT_GENERATION_PREFILL_PROFILE_COMPACT	= 1
    } 	WINML_TEXT_GENERATION_PREFILL_PROFILE;

typedef struct WINML_TEXT_GENERATION_MODEL_OPTIONS
    {
    WINML_TEXT_GENERATION_MODEL_OPTION_FIELDS presentFields;
    /* [unique][string] */ LPCWSTR compiledProgramDirectory;
    /* [unique] */ IWinMLModel *draftModel;
    WINML_COMPILED_PROGRAM_STORAGE compiledProgramStorage;
    WINML_TEXT_GENERATION_PREFILL_PROFILE prefillProfile;
    } 	WINML_TEXT_GENERATION_MODEL_OPTIONS;

typedef 
enum WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE
    {
        WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE_DEFAULT	= 0,
        WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE_FLOAT16	= 1,
        WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE_INT8	= 2
    } 	WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE;

typedef 
enum WINML_TEXT_GENERATION_COMPOSITION_KIND
    {
        WINML_TEXT_GENERATION_COMPOSITION_KIND_UNIFIED	= 0,
        WINML_TEXT_GENERATION_COMPOSITION_KIND_EMBEDDING_DECODER	= 1,
        WINML_TEXT_GENERATION_COMPOSITION_KIND_PREFILL_DECODE	= 2
    } 	WINML_TEXT_GENERATION_COMPOSITION_KIND;

typedef struct WINML_TEXT_GENERATION_COMPOSED_STAGE
    {
    /* [unique] */ IWinMLModel *model;
    UINT32 tokenInputIndex;
    UINT32 outputIndex;
    WINML_TEXT_GENERATION_OUTPUT_KIND outputKind;
    UINT32 statePairCount;
    /* [unique][size_is] */ const UINT32 *stateInputIndices;
    /* [unique][size_is] */ const UINT32 *stateOutputIndices;
    } 	WINML_TEXT_GENERATION_COMPOSED_STAGE;

typedef 
enum WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS
    {
        WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS_NONE	= 0,
        WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS_DECODE_INPUT_MODE	= 0x1,
        WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS_LOGICAL_CAPACITY	= 0x2
    } 	WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS);
typedef struct WINML_TEXT_GENERATION_COMPOSED_MODEL
    {
    WINML_TEXT_GENERATION_COMPOSED_MODEL_FIELDS presentFields;
    WINML_TEXT_GENERATION_COMPOSITION_KIND kind;
    WINML_TEXT_GENERATION_COMPOSED_STAGE model;
    /* [unique] */ IWinMLModel *tokenEmbedding;
    /* [unique] */ IWinMLModel *head;
    WINML_TEXT_GENERATION_COMPOSED_STAGE prefill;
    WINML_TEXT_GENERATION_COMPOSED_STAGE decode;
    WINML_TEXT_GENERATION_DECODE_INPUT_MODE decodeInputMode;
    UINT64 logicalCapacity;
    } 	WINML_TEXT_GENERATION_COMPOSED_MODEL;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationTaskFactory_INTERFACE_DEFINED__
#define __IWinMLTextGenerationTaskFactory_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationTaskFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationTaskFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("4692aed4-6ba5-4462-abca-23606474ea5f")
    IWinMLTextGenerationTaskFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateTextGenerationConfiguration( 
            /* [retval][out] */ IWinMLTextGenerationConfiguration **configuration) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateTextGenerationOptions( 
            /* [in] */ const WINML_TEXT_GENERATION_OPTIONS *values,
            /* [in] */ UINT32 stopTokenCount,
            /* [size_is][unique][in] */ const UINT32 *stopTokenIds,
            /* [retval][out] */ IWinMLTextGenerationOptions **options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateTextGenerationTask( 
            /* [in] */ IWinMLTokenizer *tokenizer,
            /* [in] */ WINML_TEXT_GENERATION_EOS_POLICY eosPolicy,
            /* [in] */ UINT32 eosTokenCount,
            /* [size_is][unique][in] */ const UINT32 *eosTokenIds,
            /* [retval][out] */ IWinMLTextGenerationTask **task) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationTaskFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationTaskFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationTaskFactory, CreateTextGenerationConfiguration)
        HRESULT ( STDMETHODCALLTYPE *CreateTextGenerationConfiguration )( 
            IWinMLTextGenerationTaskFactory * This,
            /* [retval][out] */ IWinMLTextGenerationConfiguration **configuration);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationTaskFactory, CreateTextGenerationOptions)
        HRESULT ( STDMETHODCALLTYPE *CreateTextGenerationOptions )( 
            IWinMLTextGenerationTaskFactory * This,
            /* [in] */ const WINML_TEXT_GENERATION_OPTIONS *values,
            /* [in] */ UINT32 stopTokenCount,
            /* [size_is][unique][in] */ const UINT32 *stopTokenIds,
            /* [retval][out] */ IWinMLTextGenerationOptions **options);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationTaskFactory, CreateTextGenerationTask)
        HRESULT ( STDMETHODCALLTYPE *CreateTextGenerationTask )( 
            IWinMLTextGenerationTaskFactory * This,
            /* [in] */ IWinMLTokenizer *tokenizer,
            /* [in] */ WINML_TEXT_GENERATION_EOS_POLICY eosPolicy,
            /* [in] */ UINT32 eosTokenCount,
            /* [size_is][unique][in] */ const UINT32 *eosTokenIds,
            /* [retval][out] */ IWinMLTextGenerationTask **task);
        
        END_INTERFACE
    } IWinMLTextGenerationTaskFactoryVtbl;

    interface IWinMLTextGenerationTaskFactory
    {
        CONST_VTBL struct IWinMLTextGenerationTaskFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationTaskFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationTaskFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationTaskFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationTaskFactory_CreateTextGenerationConfiguration(This,configuration)	\
    ( (This)->lpVtbl -> CreateTextGenerationConfiguration(This,configuration) ) 

#define IWinMLTextGenerationTaskFactory_CreateTextGenerationOptions(This,values,stopTokenCount,stopTokenIds,options)	\
    ( (This)->lpVtbl -> CreateTextGenerationOptions(This,values,stopTokenCount,stopTokenIds,options) ) 

#define IWinMLTextGenerationTaskFactory_CreateTextGenerationTask(This,tokenizer,eosPolicy,eosTokenCount,eosTokenIds,task)	\
    ( (This)->lpVtbl -> CreateTextGenerationTask(This,tokenizer,eosPolicy,eosTokenCount,eosTokenIds,task) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationTaskFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationOptions_INTERFACE_DEFINED__
#define __IWinMLTextGenerationOptions_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationOptions */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationOptions;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("839c9965-9f7b-4ae8-9eb0-3aba860ae4a4")
    IWinMLTextGenerationOptions : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetValues( 
            /* [retval][out] */ WINML_TEXT_GENERATION_OPTIONS *values) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetStopTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationOptionsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationOptions * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationOptions * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationOptions, GetValues)
        HRESULT ( STDMETHODCALLTYPE *GetValues )( 
            IWinMLTextGenerationOptions * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_OPTIONS *values);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationOptions, GetStopTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetStopTokenIds )( 
            IWinMLTextGenerationOptions * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        END_INTERFACE
    } IWinMLTextGenerationOptionsVtbl;

    interface IWinMLTextGenerationOptions
    {
        CONST_VTBL struct IWinMLTextGenerationOptionsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationOptions_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationOptions_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationOptions_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationOptions_GetValues(This,values)	\
    ( (This)->lpVtbl -> GetValues(This,values) ) 

#define IWinMLTextGenerationOptions_GetStopTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetStopTokenIds(This,tokenCount,tokenIds) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationOptions_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationConfiguration_INTERFACE_DEFINED__
#define __IWinMLTextGenerationConfiguration_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("bccfa37d-bdbf-45dd-a05e-bee588569883")
    IWinMLTextGenerationConfiguration : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetMode( 
            /* [in] */ WINML_TEXT_GENERATION_CONFIGURATION_MODE mode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetMode( 
            /* [retval][out] */ WINML_TEXT_GENERATION_CONFIGURATION_MODE *mode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetPipeline( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLPipeline *pipeline) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPipeline( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [retval][out] */ IWinMLPipeline **pipeline) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetTokenInput( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 inputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTokenInput( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *inputIndex) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetOutput( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 outputIndex,
            /* [in] */ WINML_TEXT_GENERATION_OUTPUT_KIND kind) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutput( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ WINML_TEXT_GENERATION_OUTPUT_KIND *kind) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetStateOwnerStage( 
            /* [in] */ IWinMLStage *stage) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetStateOwnerStage( 
            /* [retval][out] */ IWinMLStage **stage) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetTokenTarget( 
            /* [in] */ IWinMLExecutionTarget *target) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTokenTarget( 
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetTokenizer( 
            /* [in] */ IWinMLTokenizer *tokenizer) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTokenizer( 
            /* [retval][out] */ IWinMLTokenizer **tokenizer) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetDecodeInputMode( 
            /* [in] */ WINML_TEXT_GENERATION_DECODE_INPUT_MODE mode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDecodeInputMode( 
            /* [retval][out] */ WINML_TEXT_GENERATION_DECODE_INPUT_MODE *mode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetLogicalCapacity( 
            /* [in] */ UINT64 capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetLogicalCapacity( 
            /* [retval][out] */ UINT64 *capacity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE AddCallerOutputBinding( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 outputIndex,
            /* [in] */ IWinMLTensor *tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCallerOutputBindingCount( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [retval][out] */ UINT32 *bindingCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCallerOutputBinding( 
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ UINT32 bindingIndex,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Validate( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetMode)
        HRESULT ( STDMETHODCALLTYPE *SetMode )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_CONFIGURATION_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetMode)
        HRESULT ( STDMETHODCALLTYPE *GetMode )( 
            IWinMLTextGenerationConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_CONFIGURATION_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetPipeline)
        HRESULT ( STDMETHODCALLTYPE *SetPipeline )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLPipeline *pipeline);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetPipeline)
        HRESULT ( STDMETHODCALLTYPE *GetPipeline )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [retval][out] */ IWinMLPipeline **pipeline);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetTokenInput)
        HRESULT ( STDMETHODCALLTYPE *SetTokenInput )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 inputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetTokenInput)
        HRESULT ( STDMETHODCALLTYPE *GetTokenInput )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *inputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetOutput)
        HRESULT ( STDMETHODCALLTYPE *SetOutput )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 outputIndex,
            /* [in] */ WINML_TEXT_GENERATION_OUTPUT_KIND kind);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetOutput)
        HRESULT ( STDMETHODCALLTYPE *GetOutput )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ WINML_TEXT_GENERATION_OUTPUT_KIND *kind);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetStateOwnerStage)
        HRESULT ( STDMETHODCALLTYPE *SetStateOwnerStage )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ IWinMLStage *stage);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetStateOwnerStage)
        HRESULT ( STDMETHODCALLTYPE *GetStateOwnerStage )( 
            IWinMLTextGenerationConfiguration * This,
            /* [retval][out] */ IWinMLStage **stage);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetTokenTarget)
        HRESULT ( STDMETHODCALLTYPE *SetTokenTarget )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ IWinMLExecutionTarget *target);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetTokenTarget)
        HRESULT ( STDMETHODCALLTYPE *GetTokenTarget )( 
            IWinMLTextGenerationConfiguration * This,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *SetTokenizer )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ IWinMLTokenizer *tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *GetTokenizer )( 
            IWinMLTextGenerationConfiguration * This,
            /* [retval][out] */ IWinMLTokenizer **tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetDecodeInputMode)
        HRESULT ( STDMETHODCALLTYPE *SetDecodeInputMode )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_DECODE_INPUT_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetDecodeInputMode)
        HRESULT ( STDMETHODCALLTYPE *GetDecodeInputMode )( 
            IWinMLTextGenerationConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_DECODE_INPUT_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetLogicalCapacity)
        HRESULT ( STDMETHODCALLTYPE *SetLogicalCapacity )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ UINT64 capacity);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetLogicalCapacity)
        HRESULT ( STDMETHODCALLTYPE *GetLogicalCapacity )( 
            IWinMLTextGenerationConfiguration * This,
            /* [retval][out] */ UINT64 *capacity);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, AddCallerOutputBinding)
        HRESULT ( STDMETHODCALLTYPE *AddCallerOutputBinding )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 outputIndex,
            /* [in] */ IWinMLTensor *tensor);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetCallerOutputBindingCount)
        HRESULT ( STDMETHODCALLTYPE *GetCallerOutputBindingCount )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [retval][out] */ UINT32 *bindingCount);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetCallerOutputBinding)
        HRESULT ( STDMETHODCALLTYPE *GetCallerOutputBinding )( 
            IWinMLTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ UINT32 bindingIndex,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, Validate)
        HRESULT ( STDMETHODCALLTYPE *Validate )( 
            IWinMLTextGenerationConfiguration * This);
        
        END_INTERFACE
    } IWinMLTextGenerationConfigurationVtbl;

    interface IWinMLTextGenerationConfiguration
    {
        CONST_VTBL struct IWinMLTextGenerationConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationConfiguration_SetMode(This,mode)	\
    ( (This)->lpVtbl -> SetMode(This,mode) ) 

#define IWinMLTextGenerationConfiguration_GetMode(This,mode)	\
    ( (This)->lpVtbl -> GetMode(This,mode) ) 

#define IWinMLTextGenerationConfiguration_SetPipeline(This,phase,pipeline)	\
    ( (This)->lpVtbl -> SetPipeline(This,phase,pipeline) ) 

#define IWinMLTextGenerationConfiguration_GetPipeline(This,phase,pipeline)	\
    ( (This)->lpVtbl -> GetPipeline(This,phase,pipeline) ) 

#define IWinMLTextGenerationConfiguration_SetTokenInput(This,phase,stage,inputIndex)	\
    ( (This)->lpVtbl -> SetTokenInput(This,phase,stage,inputIndex) ) 

#define IWinMLTextGenerationConfiguration_GetTokenInput(This,phase,stage,inputIndex)	\
    ( (This)->lpVtbl -> GetTokenInput(This,phase,stage,inputIndex) ) 

#define IWinMLTextGenerationConfiguration_SetOutput(This,phase,stage,outputIndex,kind)	\
    ( (This)->lpVtbl -> SetOutput(This,phase,stage,outputIndex,kind) ) 

#define IWinMLTextGenerationConfiguration_GetOutput(This,phase,stage,outputIndex,kind)	\
    ( (This)->lpVtbl -> GetOutput(This,phase,stage,outputIndex,kind) ) 

#define IWinMLTextGenerationConfiguration_SetStateOwnerStage(This,stage)	\
    ( (This)->lpVtbl -> SetStateOwnerStage(This,stage) ) 

#define IWinMLTextGenerationConfiguration_GetStateOwnerStage(This,stage)	\
    ( (This)->lpVtbl -> GetStateOwnerStage(This,stage) ) 

#define IWinMLTextGenerationConfiguration_SetTokenTarget(This,target)	\
    ( (This)->lpVtbl -> SetTokenTarget(This,target) ) 

#define IWinMLTextGenerationConfiguration_GetTokenTarget(This,target)	\
    ( (This)->lpVtbl -> GetTokenTarget(This,target) ) 

#define IWinMLTextGenerationConfiguration_SetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> SetTokenizer(This,tokenizer) ) 

#define IWinMLTextGenerationConfiguration_GetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> GetTokenizer(This,tokenizer) ) 

#define IWinMLTextGenerationConfiguration_SetDecodeInputMode(This,mode)	\
    ( (This)->lpVtbl -> SetDecodeInputMode(This,mode) ) 

#define IWinMLTextGenerationConfiguration_GetDecodeInputMode(This,mode)	\
    ( (This)->lpVtbl -> GetDecodeInputMode(This,mode) ) 

#define IWinMLTextGenerationConfiguration_SetLogicalCapacity(This,capacity)	\
    ( (This)->lpVtbl -> SetLogicalCapacity(This,capacity) ) 

#define IWinMLTextGenerationConfiguration_GetLogicalCapacity(This,capacity)	\
    ( (This)->lpVtbl -> GetLogicalCapacity(This,capacity) ) 

#define IWinMLTextGenerationConfiguration_AddCallerOutputBinding(This,phase,stage,outputIndex,tensor)	\
    ( (This)->lpVtbl -> AddCallerOutputBinding(This,phase,stage,outputIndex,tensor) ) 

#define IWinMLTextGenerationConfiguration_GetCallerOutputBindingCount(This,phase,bindingCount)	\
    ( (This)->lpVtbl -> GetCallerOutputBindingCount(This,phase,bindingCount) ) 

#define IWinMLTextGenerationConfiguration_GetCallerOutputBinding(This,phase,bindingIndex,stage,outputIndex,tensor)	\
    ( (This)->lpVtbl -> GetCallerOutputBinding(This,phase,bindingIndex,stage,outputIndex,tensor) ) 

#define IWinMLTextGenerationConfiguration_Validate(This)	\
    ( (This)->lpVtbl -> Validate(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationConfiguration_INTERFACE_DEFINED__ */


#ifndef __IWinMLModelTextGenerationConfiguration_INTERFACE_DEFINED__
#define __IWinMLModelTextGenerationConfiguration_INTERFACE_DEFINED__

/* interface IWinMLModelTextGenerationConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelTextGenerationConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("984e9699-2339-4c7c-88ea-c1b770945ad0")
    IWinMLModelTextGenerationConfiguration : public IWinMLTextGenerationConfiguration
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetModel( 
            /* [in] */ IWinMLExecutionTarget *target,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ const WINML_TEXT_GENERATION_MODEL_OPTIONS *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetComposition( 
            /* [in] */ IWinMLExecutionTarget *target,
            /* [in] */ const WINML_TEXT_GENERATION_COMPOSED_MODEL *description,
            /* [unique][in] */ const WINML_TEXT_GENERATION_MODEL_OPTIONS *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetKeyValueCacheType( 
            /* [in] */ WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE type) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetKeyValueCacheType( 
            /* [retval][out] */ WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE *type) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelTextGenerationConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelTextGenerationConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelTextGenerationConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetMode)
        HRESULT ( STDMETHODCALLTYPE *SetMode )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_CONFIGURATION_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetMode)
        HRESULT ( STDMETHODCALLTYPE *GetMode )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_CONFIGURATION_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetPipeline)
        HRESULT ( STDMETHODCALLTYPE *SetPipeline )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLPipeline *pipeline);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetPipeline)
        HRESULT ( STDMETHODCALLTYPE *GetPipeline )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [retval][out] */ IWinMLPipeline **pipeline);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetTokenInput)
        HRESULT ( STDMETHODCALLTYPE *SetTokenInput )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 inputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetTokenInput)
        HRESULT ( STDMETHODCALLTYPE *GetTokenInput )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *inputIndex);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetOutput)
        HRESULT ( STDMETHODCALLTYPE *SetOutput )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 outputIndex,
            /* [in] */ WINML_TEXT_GENERATION_OUTPUT_KIND kind);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetOutput)
        HRESULT ( STDMETHODCALLTYPE *GetOutput )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ WINML_TEXT_GENERATION_OUTPUT_KIND *kind);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetStateOwnerStage)
        HRESULT ( STDMETHODCALLTYPE *SetStateOwnerStage )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ IWinMLStage *stage);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetStateOwnerStage)
        HRESULT ( STDMETHODCALLTYPE *GetStateOwnerStage )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ IWinMLStage **stage);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetTokenTarget)
        HRESULT ( STDMETHODCALLTYPE *SetTokenTarget )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ IWinMLExecutionTarget *target);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetTokenTarget)
        HRESULT ( STDMETHODCALLTYPE *GetTokenTarget )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *SetTokenizer )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ IWinMLTokenizer *tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *GetTokenizer )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ IWinMLTokenizer **tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetDecodeInputMode)
        HRESULT ( STDMETHODCALLTYPE *SetDecodeInputMode )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_DECODE_INPUT_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetDecodeInputMode)
        HRESULT ( STDMETHODCALLTYPE *GetDecodeInputMode )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_DECODE_INPUT_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, SetLogicalCapacity)
        HRESULT ( STDMETHODCALLTYPE *SetLogicalCapacity )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ UINT64 capacity);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetLogicalCapacity)
        HRESULT ( STDMETHODCALLTYPE *GetLogicalCapacity )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ UINT64 *capacity);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, AddCallerOutputBinding)
        HRESULT ( STDMETHODCALLTYPE *AddCallerOutputBinding )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ IWinMLStage *stage,
            /* [in] */ UINT32 outputIndex,
            /* [in] */ IWinMLTensor *tensor);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetCallerOutputBindingCount)
        HRESULT ( STDMETHODCALLTYPE *GetCallerOutputBindingCount )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [retval][out] */ UINT32 *bindingCount);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, GetCallerOutputBinding)
        HRESULT ( STDMETHODCALLTYPE *GetCallerOutputBinding )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_PIPELINE_PHASE phase,
            /* [in] */ UINT32 bindingIndex,
            /* [out] */ IWinMLStage **stage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConfiguration, Validate)
        HRESULT ( STDMETHODCALLTYPE *Validate )( 
            IWinMLModelTextGenerationConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLModelTextGenerationConfiguration, SetModel)
        HRESULT ( STDMETHODCALLTYPE *SetModel )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ IWinMLExecutionTarget *target,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ const WINML_TEXT_GENERATION_MODEL_OPTIONS *options);
        
        DECLSPEC_XFGVIRT(IWinMLModelTextGenerationConfiguration, SetComposition)
        HRESULT ( STDMETHODCALLTYPE *SetComposition )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ IWinMLExecutionTarget *target,
            /* [in] */ const WINML_TEXT_GENERATION_COMPOSED_MODEL *description,
            /* [unique][in] */ const WINML_TEXT_GENERATION_MODEL_OPTIONS *options);
        
        DECLSPEC_XFGVIRT(IWinMLModelTextGenerationConfiguration, SetKeyValueCacheType)
        HRESULT ( STDMETHODCALLTYPE *SetKeyValueCacheType )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [in] */ WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE type);
        
        DECLSPEC_XFGVIRT(IWinMLModelTextGenerationConfiguration, GetKeyValueCacheType)
        HRESULT ( STDMETHODCALLTYPE *GetKeyValueCacheType )( 
            IWinMLModelTextGenerationConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE *type);
        
        END_INTERFACE
    } IWinMLModelTextGenerationConfigurationVtbl;

    interface IWinMLModelTextGenerationConfiguration
    {
        CONST_VTBL struct IWinMLModelTextGenerationConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelTextGenerationConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelTextGenerationConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelTextGenerationConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelTextGenerationConfiguration_SetMode(This,mode)	\
    ( (This)->lpVtbl -> SetMode(This,mode) ) 

#define IWinMLModelTextGenerationConfiguration_GetMode(This,mode)	\
    ( (This)->lpVtbl -> GetMode(This,mode) ) 

#define IWinMLModelTextGenerationConfiguration_SetPipeline(This,phase,pipeline)	\
    ( (This)->lpVtbl -> SetPipeline(This,phase,pipeline) ) 

#define IWinMLModelTextGenerationConfiguration_GetPipeline(This,phase,pipeline)	\
    ( (This)->lpVtbl -> GetPipeline(This,phase,pipeline) ) 

#define IWinMLModelTextGenerationConfiguration_SetTokenInput(This,phase,stage,inputIndex)	\
    ( (This)->lpVtbl -> SetTokenInput(This,phase,stage,inputIndex) ) 

#define IWinMLModelTextGenerationConfiguration_GetTokenInput(This,phase,stage,inputIndex)	\
    ( (This)->lpVtbl -> GetTokenInput(This,phase,stage,inputIndex) ) 

#define IWinMLModelTextGenerationConfiguration_SetOutput(This,phase,stage,outputIndex,kind)	\
    ( (This)->lpVtbl -> SetOutput(This,phase,stage,outputIndex,kind) ) 

#define IWinMLModelTextGenerationConfiguration_GetOutput(This,phase,stage,outputIndex,kind)	\
    ( (This)->lpVtbl -> GetOutput(This,phase,stage,outputIndex,kind) ) 

#define IWinMLModelTextGenerationConfiguration_SetStateOwnerStage(This,stage)	\
    ( (This)->lpVtbl -> SetStateOwnerStage(This,stage) ) 

#define IWinMLModelTextGenerationConfiguration_GetStateOwnerStage(This,stage)	\
    ( (This)->lpVtbl -> GetStateOwnerStage(This,stage) ) 

#define IWinMLModelTextGenerationConfiguration_SetTokenTarget(This,target)	\
    ( (This)->lpVtbl -> SetTokenTarget(This,target) ) 

#define IWinMLModelTextGenerationConfiguration_GetTokenTarget(This,target)	\
    ( (This)->lpVtbl -> GetTokenTarget(This,target) ) 

#define IWinMLModelTextGenerationConfiguration_SetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> SetTokenizer(This,tokenizer) ) 

#define IWinMLModelTextGenerationConfiguration_GetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> GetTokenizer(This,tokenizer) ) 

#define IWinMLModelTextGenerationConfiguration_SetDecodeInputMode(This,mode)	\
    ( (This)->lpVtbl -> SetDecodeInputMode(This,mode) ) 

#define IWinMLModelTextGenerationConfiguration_GetDecodeInputMode(This,mode)	\
    ( (This)->lpVtbl -> GetDecodeInputMode(This,mode) ) 

#define IWinMLModelTextGenerationConfiguration_SetLogicalCapacity(This,capacity)	\
    ( (This)->lpVtbl -> SetLogicalCapacity(This,capacity) ) 

#define IWinMLModelTextGenerationConfiguration_GetLogicalCapacity(This,capacity)	\
    ( (This)->lpVtbl -> GetLogicalCapacity(This,capacity) ) 

#define IWinMLModelTextGenerationConfiguration_AddCallerOutputBinding(This,phase,stage,outputIndex,tensor)	\
    ( (This)->lpVtbl -> AddCallerOutputBinding(This,phase,stage,outputIndex,tensor) ) 

#define IWinMLModelTextGenerationConfiguration_GetCallerOutputBindingCount(This,phase,bindingCount)	\
    ( (This)->lpVtbl -> GetCallerOutputBindingCount(This,phase,bindingCount) ) 

#define IWinMLModelTextGenerationConfiguration_GetCallerOutputBinding(This,phase,bindingIndex,stage,outputIndex,tensor)	\
    ( (This)->lpVtbl -> GetCallerOutputBinding(This,phase,bindingIndex,stage,outputIndex,tensor) ) 

#define IWinMLModelTextGenerationConfiguration_Validate(This)	\
    ( (This)->lpVtbl -> Validate(This) ) 


#define IWinMLModelTextGenerationConfiguration_SetModel(This,target,model,options)	\
    ( (This)->lpVtbl -> SetModel(This,target,model,options) ) 

#define IWinMLModelTextGenerationConfiguration_SetComposition(This,target,description,options)	\
    ( (This)->lpVtbl -> SetComposition(This,target,description,options) ) 

#define IWinMLModelTextGenerationConfiguration_SetKeyValueCacheType(This,type)	\
    ( (This)->lpVtbl -> SetKeyValueCacheType(This,type) ) 

#define IWinMLModelTextGenerationConfiguration_GetKeyValueCacheType(This,type)	\
    ( (This)->lpVtbl -> GetKeyValueCacheType(This,type) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelTextGenerationConfiguration_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationTask_INTERFACE_DEFINED__
#define __IWinMLTextGenerationTask_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationTask */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationTask;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a27d1316-84a7-4c75-9f66-08f0f2a73a04")
    IWinMLTextGenerationTask : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetTokenizer( 
            /* [retval][out] */ IWinMLTokenizer **tokenizer) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDefaultEosTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateSession( 
            /* [in] */ IWinMLTextGenerationConfiguration *configuration,
            /* [retval][out] */ IWinMLTextGenerationSession **session) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationTaskVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationTask * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationTask * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationTask * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationTask, GetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *GetTokenizer )( 
            IWinMLTextGenerationTask * This,
            /* [retval][out] */ IWinMLTokenizer **tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationTask, GetDefaultEosTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetDefaultEosTokenIds )( 
            IWinMLTextGenerationTask * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationTask, CreateSession)
        HRESULT ( STDMETHODCALLTYPE *CreateSession )( 
            IWinMLTextGenerationTask * This,
            /* [in] */ IWinMLTextGenerationConfiguration *configuration,
            /* [retval][out] */ IWinMLTextGenerationSession **session);
        
        END_INTERFACE
    } IWinMLTextGenerationTaskVtbl;

    interface IWinMLTextGenerationTask
    {
        CONST_VTBL struct IWinMLTextGenerationTaskVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationTask_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationTask_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationTask_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationTask_GetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> GetTokenizer(This,tokenizer) ) 

#define IWinMLTextGenerationTask_GetDefaultEosTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetDefaultEosTokenIds(This,tokenCount,tokenIds) ) 

#define IWinMLTextGenerationTask_CreateSession(This,configuration,session)	\
    ( (This)->lpVtbl -> CreateSession(This,configuration,session) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationTask_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0005 */
/* [local] */ 

typedef 
enum WINML_GENERATION_SEGMENT_KIND
    {
        WINML_GENERATION_SEGMENT_KIND_TOKENS	= 0,
        WINML_GENERATION_SEGMENT_KIND_EMBEDDINGS	= 1
    } 	WINML_GENERATION_SEGMENT_KIND;

typedef struct WINML_GENERATION_SEGMENT
    {
    WINML_GENERATION_SEGMENT_KIND kind;
    UINT32 tokenCount;
    /* [size_is][unique] */ const UINT32 *tokenIds;
    /* [unique] */ IWinMLTensor *embeddings;
    /* [unique] */ IWinMLSequenceSegmentLayout *layout;
    } 	WINML_GENERATION_SEGMENT;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0005_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0005_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationSession_INTERFACE_DEFINED__
#define __IWinMLTextGenerationSession_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationSession */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationSession;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d7757415-badb-448f-832d-1dcd7aed2e68")
    IWinMLTextGenerationSession : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetState( 
            /* [retval][out] */ WINML_TEXT_GENERATION_SESSION_STATE *state) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetRuntime( 
            /* [retval][out] */ IWinMLRuntime **runtime) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetConfiguration( 
            /* [retval][out] */ IWinMLTextGenerationConfiguration **configuration) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GenerateText( 
            /* [string][in] */ LPCWSTR prompt,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GenerateTokens( 
            /* [in] */ UINT32 tokenCount,
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ContinueTokens( 
            /* [in] */ UINT32 tokenCount,
            /* [size_is][unique][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Reset( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateMediaEncoderFromFile( 
            /* [string][in] */ LPCWSTR encoderPath,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [retval][out] */ IWinMLMediaEncoder **encoder) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GenerateSegments( 
            /* [in] */ UINT32 segmentCount,
            /* [size_is][in] */ const WINML_GENERATION_SEGMENT *segments,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCapabilities( 
            /* [retval][out] */ WINML_TEXT_GENERATION_CAPABILITIES *capabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetKeyValueCacheType( 
            /* [retval][out] */ WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE *type) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationSessionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationSession * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationSession * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GetState)
        HRESULT ( STDMETHODCALLTYPE *GetState )( 
            IWinMLTextGenerationSession * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_SESSION_STATE *state);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GetRuntime)
        HRESULT ( STDMETHODCALLTYPE *GetRuntime )( 
            IWinMLTextGenerationSession * This,
            /* [retval][out] */ IWinMLRuntime **runtime);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GetConfiguration)
        HRESULT ( STDMETHODCALLTYPE *GetConfiguration )( 
            IWinMLTextGenerationSession * This,
            /* [retval][out] */ IWinMLTextGenerationConfiguration **configuration);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GenerateText)
        HRESULT ( STDMETHODCALLTYPE *GenerateText )( 
            IWinMLTextGenerationSession * This,
            /* [string][in] */ LPCWSTR prompt,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GenerateTokens)
        HRESULT ( STDMETHODCALLTYPE *GenerateTokens )( 
            IWinMLTextGenerationSession * This,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, ContinueTokens)
        HRESULT ( STDMETHODCALLTYPE *ContinueTokens )( 
            IWinMLTextGenerationSession * This,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][unique][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, Reset)
        HRESULT ( STDMETHODCALLTYPE *Reset )( 
            IWinMLTextGenerationSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLTextGenerationSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, CreateMediaEncoderFromFile)
        HRESULT ( STDMETHODCALLTYPE *CreateMediaEncoderFromFile )( 
            IWinMLTextGenerationSession * This,
            /* [string][in] */ LPCWSTR encoderPath,
            /* [unique][in] */ IWinMLExecutionTarget *target,
            /* [retval][out] */ IWinMLMediaEncoder **encoder);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GenerateSegments)
        HRESULT ( STDMETHODCALLTYPE *GenerateSegments )( 
            IWinMLTextGenerationSession * This,
            /* [in] */ UINT32 segmentCount,
            /* [size_is][in] */ const WINML_GENERATION_SEGMENT *segments,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GetCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetCapabilities )( 
            IWinMLTextGenerationSession * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_CAPABILITIES *capabilities);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSession, GetKeyValueCacheType)
        HRESULT ( STDMETHODCALLTYPE *GetKeyValueCacheType )( 
            IWinMLTextGenerationSession * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_KEY_VALUE_CACHE_TYPE *type);
        
        END_INTERFACE
    } IWinMLTextGenerationSessionVtbl;

    interface IWinMLTextGenerationSession
    {
        CONST_VTBL struct IWinMLTextGenerationSessionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationSession_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationSession_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationSession_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationSession_GetState(This,state)	\
    ( (This)->lpVtbl -> GetState(This,state) ) 

#define IWinMLTextGenerationSession_GetRuntime(This,runtime)	\
    ( (This)->lpVtbl -> GetRuntime(This,runtime) ) 

#define IWinMLTextGenerationSession_GetConfiguration(This,configuration)	\
    ( (This)->lpVtbl -> GetConfiguration(This,configuration) ) 

#define IWinMLTextGenerationSession_GenerateText(This,prompt,options,cancellation,stream)	\
    ( (This)->lpVtbl -> GenerateText(This,prompt,options,cancellation,stream) ) 

#define IWinMLTextGenerationSession_GenerateTokens(This,tokenCount,tokenIds,options,cancellation,stream)	\
    ( (This)->lpVtbl -> GenerateTokens(This,tokenCount,tokenIds,options,cancellation,stream) ) 

#define IWinMLTextGenerationSession_ContinueTokens(This,tokenCount,tokenIds,options,cancellation,stream)	\
    ( (This)->lpVtbl -> ContinueTokens(This,tokenCount,tokenIds,options,cancellation,stream) ) 

#define IWinMLTextGenerationSession_Reset(This)	\
    ( (This)->lpVtbl -> Reset(This) ) 

#define IWinMLTextGenerationSession_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#define IWinMLTextGenerationSession_CreateMediaEncoderFromFile(This,encoderPath,target,encoder)	\
    ( (This)->lpVtbl -> CreateMediaEncoderFromFile(This,encoderPath,target,encoder) ) 

#define IWinMLTextGenerationSession_GenerateSegments(This,segmentCount,segments,options,cancellation,stream)	\
    ( (This)->lpVtbl -> GenerateSegments(This,segmentCount,segments,options,cancellation,stream) ) 

#define IWinMLTextGenerationSession_GetCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetCapabilities(This,capabilities) ) 

#define IWinMLTextGenerationSession_GetKeyValueCacheType(This,type)	\
    ( (This)->lpVtbl -> GetKeyValueCacheType(This,type) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationSession_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationSequenceDisclosure_INTERFACE_DEFINED__
#define __IWinMLTextGenerationSequenceDisclosure_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationSequenceDisclosure */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationSequenceDisclosure;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("0c1b7e58-5a2d-4f96-8a34-2d6f9e1c4b70")
    IWinMLTextGenerationSequenceDisclosure : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetSequenceState( 
            /* [retval][out] */ WINML_TEXT_GENERATION_SEQUENCE_STATE *state) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetRetainedTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationSequenceDisclosureVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationSequenceDisclosure * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationSequenceDisclosure * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationSequenceDisclosure * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSequenceDisclosure, GetSequenceState)
        HRESULT ( STDMETHODCALLTYPE *GetSequenceState )( 
            IWinMLTextGenerationSequenceDisclosure * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_SEQUENCE_STATE *state);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSequenceDisclosure, GetRetainedTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetRetainedTokenIds )( 
            IWinMLTextGenerationSequenceDisclosure * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        END_INTERFACE
    } IWinMLTextGenerationSequenceDisclosureVtbl;

    interface IWinMLTextGenerationSequenceDisclosure
    {
        CONST_VTBL struct IWinMLTextGenerationSequenceDisclosureVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationSequenceDisclosure_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationSequenceDisclosure_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationSequenceDisclosure_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationSequenceDisclosure_GetSequenceState(This,state)	\
    ( (This)->lpVtbl -> GetSequenceState(This,state) ) 

#define IWinMLTextGenerationSequenceDisclosure_GetRetainedTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetRetainedTokenIds(This,tokenCount,tokenIds) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationSequenceDisclosure_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationConstraintSession_INTERFACE_DEFINED__
#define __IWinMLTextGenerationConstraintSession_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationConstraintSession */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationConstraintSession;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("4929bad7-6223-41f5-8ef7-217d5b811749")
    IWinMLTextGenerationConstraintSession : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GenerateTokensWithConstraint( 
            /* [in] */ UINT32 tokenCount,
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTokenConstraint *constraint,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GenerateSegmentsWithConstraint( 
            /* [in] */ UINT32 segmentCount,
            /* [size_is][in] */ const WINML_GENERATION_SEGMENT *segments,
            /* [in] */ IWinMLTokenConstraint *constraint,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationConstraintSessionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationConstraintSession * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationConstraintSession * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationConstraintSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConstraintSession, GenerateTokensWithConstraint)
        HRESULT ( STDMETHODCALLTYPE *GenerateTokensWithConstraint )( 
            IWinMLTextGenerationConstraintSession * This,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTokenConstraint *constraint,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConstraintSession, GenerateSegmentsWithConstraint)
        HRESULT ( STDMETHODCALLTYPE *GenerateSegmentsWithConstraint )( 
            IWinMLTextGenerationConstraintSession * This,
            /* [in] */ UINT32 segmentCount,
            /* [size_is][in] */ const WINML_GENERATION_SEGMENT *segments,
            /* [in] */ IWinMLTokenConstraint *constraint,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        END_INTERFACE
    } IWinMLTextGenerationConstraintSessionVtbl;

    interface IWinMLTextGenerationConstraintSession
    {
        CONST_VTBL struct IWinMLTextGenerationConstraintSessionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationConstraintSession_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationConstraintSession_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationConstraintSession_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationConstraintSession_GenerateTokensWithConstraint(This,tokenCount,tokenIds,constraint,options,cancellation,stream)	\
    ( (This)->lpVtbl -> GenerateTokensWithConstraint(This,tokenCount,tokenIds,constraint,options,cancellation,stream) ) 

#define IWinMLTextGenerationConstraintSession_GenerateSegmentsWithConstraint(This,segmentCount,segments,constraint,options,cancellation,stream)	\
    ( (This)->lpVtbl -> GenerateSegmentsWithConstraint(This,segmentCount,segments,constraint,options,cancellation,stream) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationConstraintSession_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationConstraintContinuation_INTERFACE_DEFINED__
#define __IWinMLTextGenerationConstraintContinuation_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationConstraintContinuation */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationConstraintContinuation;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("bb0f6a13-9c47-4e8a-b52e-71d3f0a86c19")
    IWinMLTextGenerationConstraintContinuation : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE ContinueTokensWithConstraint( 
            /* [in] */ UINT32 tokenCount,
            /* [size_is][unique][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTokenConstraint *constraint,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationConstraintContinuationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationConstraintContinuation * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationConstraintContinuation * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationConstraintContinuation * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationConstraintContinuation, ContinueTokensWithConstraint)
        HRESULT ( STDMETHODCALLTYPE *ContinueTokensWithConstraint )( 
            IWinMLTextGenerationConstraintContinuation * This,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][unique][in] */ const UINT32 *tokenIds,
            /* [in] */ IWinMLTokenConstraint *constraint,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        END_INTERFACE
    } IWinMLTextGenerationConstraintContinuationVtbl;

    interface IWinMLTextGenerationConstraintContinuation
    {
        CONST_VTBL struct IWinMLTextGenerationConstraintContinuationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationConstraintContinuation_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationConstraintContinuation_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationConstraintContinuation_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationConstraintContinuation_ContinueTokensWithConstraint(This,tokenCount,tokenIds,constraint,options,cancellation,stream)	\
    ( (This)->lpVtbl -> ContinueTokensWithConstraint(This,tokenCount,tokenIds,constraint,options,cancellation,stream) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationConstraintContinuation_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationPullStream_INTERFACE_DEFINED__
#define __IWinMLTextGenerationPullStream_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationPullStream */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationPullStream;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("c3ae34bb-44e4-4262-bf8f-db434def63ff")
    IWinMLTextGenerationPullStream : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE ReadNext( 
            /* [out] */ WINML_TEXT_GENERATION_READ_STATUS *readStatus,
            /* [out] */ UINT32 *tokenId,
            /* [string][out] */ LPCWSTR *fragment) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetResult( 
            /* [retval][out] */ IWinMLTextGenerationResult **result) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationPullStreamVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationPullStream * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationPullStream * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationPullStream * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationPullStream, ReadNext)
        HRESULT ( STDMETHODCALLTYPE *ReadNext )( 
            IWinMLTextGenerationPullStream * This,
            /* [out] */ WINML_TEXT_GENERATION_READ_STATUS *readStatus,
            /* [out] */ UINT32 *tokenId,
            /* [string][out] */ LPCWSTR *fragment);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationPullStream, GetResult)
        HRESULT ( STDMETHODCALLTYPE *GetResult )( 
            IWinMLTextGenerationPullStream * This,
            /* [retval][out] */ IWinMLTextGenerationResult **result);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationPullStream, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLTextGenerationPullStream * This);
        
        END_INTERFACE
    } IWinMLTextGenerationPullStreamVtbl;

    interface IWinMLTextGenerationPullStream
    {
        CONST_VTBL struct IWinMLTextGenerationPullStreamVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationPullStream_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationPullStream_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationPullStream_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationPullStream_ReadNext(This,readStatus,tokenId,fragment)	\
    ( (This)->lpVtbl -> ReadNext(This,readStatus,tokenId,fragment) ) 

#define IWinMLTextGenerationPullStream_GetResult(This,result)	\
    ( (This)->lpVtbl -> GetResult(This,result) ) 

#define IWinMLTextGenerationPullStream_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationPullStream_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationResult_INTERFACE_DEFINED__
#define __IWinMLTextGenerationResult_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("8b73a588-f47f-46f7-9a17-d9600f2bff83")
    IWinMLTextGenerationResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetText( 
            /* [string][out] */ LPCWSTR *text) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetFinishReason( 
            /* [retval][out] */ WINML_TEXT_GENERATION_FINISH_REASON *reason) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetErrorCode( 
            /* [retval][out] */ HRESULT *errorCode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPromptTokenCount( 
            /* [retval][out] */ UINT32 *promptTokenCount) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationResult, GetText)
        HRESULT ( STDMETHODCALLTYPE *GetText )( 
            IWinMLTextGenerationResult * This,
            /* [string][out] */ LPCWSTR *text);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationResult, GetTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetTokenIds )( 
            IWinMLTextGenerationResult * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationResult, GetFinishReason)
        HRESULT ( STDMETHODCALLTYPE *GetFinishReason )( 
            IWinMLTextGenerationResult * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_FINISH_REASON *reason);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationResult, GetErrorCode)
        HRESULT ( STDMETHODCALLTYPE *GetErrorCode )( 
            IWinMLTextGenerationResult * This,
            /* [retval][out] */ HRESULT *errorCode);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationResult, GetPromptTokenCount)
        HRESULT ( STDMETHODCALLTYPE *GetPromptTokenCount )( 
            IWinMLTextGenerationResult * This,
            /* [retval][out] */ UINT32 *promptTokenCount);
        
        END_INTERFACE
    } IWinMLTextGenerationResultVtbl;

    interface IWinMLTextGenerationResult
    {
        CONST_VTBL struct IWinMLTextGenerationResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationResult_GetText(This,text)	\
    ( (This)->lpVtbl -> GetText(This,text) ) 

#define IWinMLTextGenerationResult_GetTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetTokenIds(This,tokenCount,tokenIds) ) 

#define IWinMLTextGenerationResult_GetFinishReason(This,reason)	\
    ( (This)->lpVtbl -> GetFinishReason(This,reason) ) 

#define IWinMLTextGenerationResult_GetErrorCode(This,errorCode)	\
    ( (This)->lpVtbl -> GetErrorCode(This,errorCode) ) 

#define IWinMLTextGenerationResult_GetPromptTokenCount(This,promptTokenCount)	\
    ( (This)->lpVtbl -> GetPromptTokenCount(This,promptTokenCount) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationResult_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0011 */
/* [local] */ 

typedef 
enum WINML_TEXT_GENERATION_SPECULATIVE_METHOD
    {
        WINML_TEXT_GENERATION_SPECULATIVE_METHOD_NONE	= 0,
        WINML_TEXT_GENERATION_SPECULATIVE_METHOD_MODEL	= 1,
        WINML_TEXT_GENERATION_SPECULATIVE_METHOD_DRAFT_MODEL	= 2,
        WINML_TEXT_GENERATION_SPECULATIVE_METHOD_PROMPT_LOOKUP	= 3
    } 	WINML_TEXT_GENERATION_SPECULATIVE_METHOD;

typedef struct WINML_TEXT_GENERATION_SPECULATIVE_OPTIONS
    {
    WINML_TEXT_GENERATION_SPECULATIVE_METHOD method;
    UINT32 draftTokenCount;
    } 	WINML_TEXT_GENERATION_SPECULATIVE_OPTIONS;

typedef 
enum WINML_TEXT_GENERATION_DRAFT_SOURCE
    {
        WINML_TEXT_GENERATION_DRAFT_SOURCE_NONE	= 0,
        WINML_TEXT_GENERATION_DRAFT_SOURCE_MODEL_LAYERS	= 1,
        WINML_TEXT_GENERATION_DRAFT_SOURCE_COMPANION_MODEL	= 2,
        WINML_TEXT_GENERATION_DRAFT_SOURCE_DRAFT_MODEL	= 3,
        WINML_TEXT_GENERATION_DRAFT_SOURCE_SEQUENCE	= 4
    } 	WINML_TEXT_GENERATION_DRAFT_SOURCE;

typedef struct WINML_TEXT_GENERATION_SPECULATIVE_METHOD_SUPPORT
    {
    BOOL supported;
    WINML_TEXT_GENERATION_DRAFT_SOURCE draftSource;
    UINT32 defaultDraftTokenCount;
    UINT32 maxDraftTokenCount;
    BOOL modelDraftLayersPresent;
    } 	WINML_TEXT_GENERATION_SPECULATIVE_METHOD_SUPPORT;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0011_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0011_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationSpeculativeConfiguration_INTERFACE_DEFINED__
#define __IWinMLTextGenerationSpeculativeConfiguration_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationSpeculativeConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationSpeculativeConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("5d0e7c4a-2f1b-4a86-9c3e-7b4d8e1f6a52")
    IWinMLTextGenerationSpeculativeConfiguration : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetSpeculativeOptions( 
            /* [in] */ const WINML_TEXT_GENERATION_SPECULATIVE_OPTIONS *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSpeculativeOptions( 
            /* [retval][out] */ WINML_TEXT_GENERATION_SPECULATIVE_OPTIONS *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetDraftPipeline( 
            /* [in][unique] */ IWinMLPipeline *pipeline,
            /* [in][unique] */ IWinMLStage *inputStage,
            /* [in] */ UINT32 inputIndex,
            /* [in][unique] */ IWinMLStage *outputStage,
            /* [in] */ UINT32 outputIndex,
            /* [in][unique] */ IWinMLStage *stateOwnerStage) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetDraftPipeline( 
            /* [out] */ IWinMLPipeline **pipeline,
            /* [out] */ IWinMLStage **inputStage,
            /* [out] */ UINT32 *inputIndex,
            /* [out] */ IWinMLStage **outputStage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ IWinMLStage **stateOwnerStage) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationSpeculativeConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationSpeculativeConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationSpeculativeConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationSpeculativeConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSpeculativeConfiguration, SetSpeculativeOptions)
        HRESULT ( STDMETHODCALLTYPE *SetSpeculativeOptions )( 
            IWinMLTextGenerationSpeculativeConfiguration * This,
            /* [in] */ const WINML_TEXT_GENERATION_SPECULATIVE_OPTIONS *options);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSpeculativeConfiguration, GetSpeculativeOptions)
        HRESULT ( STDMETHODCALLTYPE *GetSpeculativeOptions )( 
            IWinMLTextGenerationSpeculativeConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_SPECULATIVE_OPTIONS *options);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSpeculativeConfiguration, SetDraftPipeline)
        HRESULT ( STDMETHODCALLTYPE *SetDraftPipeline )( 
            IWinMLTextGenerationSpeculativeConfiguration * This,
            /* [in][unique] */ IWinMLPipeline *pipeline,
            /* [in][unique] */ IWinMLStage *inputStage,
            /* [in] */ UINT32 inputIndex,
            /* [in][unique] */ IWinMLStage *outputStage,
            /* [in] */ UINT32 outputIndex,
            /* [in][unique] */ IWinMLStage *stateOwnerStage);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSpeculativeConfiguration, GetDraftPipeline)
        HRESULT ( STDMETHODCALLTYPE *GetDraftPipeline )( 
            IWinMLTextGenerationSpeculativeConfiguration * This,
            /* [out] */ IWinMLPipeline **pipeline,
            /* [out] */ IWinMLStage **inputStage,
            /* [out] */ UINT32 *inputIndex,
            /* [out] */ IWinMLStage **outputStage,
            /* [out] */ UINT32 *outputIndex,
            /* [out] */ IWinMLStage **stateOwnerStage);
        
        END_INTERFACE
    } IWinMLTextGenerationSpeculativeConfigurationVtbl;

    interface IWinMLTextGenerationSpeculativeConfiguration
    {
        CONST_VTBL struct IWinMLTextGenerationSpeculativeConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationSpeculativeConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationSpeculativeConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationSpeculativeConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationSpeculativeConfiguration_SetSpeculativeOptions(This,options)	\
    ( (This)->lpVtbl -> SetSpeculativeOptions(This,options) ) 

#define IWinMLTextGenerationSpeculativeConfiguration_GetSpeculativeOptions(This,options)	\
    ( (This)->lpVtbl -> GetSpeculativeOptions(This,options) ) 

#define IWinMLTextGenerationSpeculativeConfiguration_SetDraftPipeline(This,pipeline,inputStage,inputIndex,outputStage,outputIndex,stateOwnerStage)	\
    ( (This)->lpVtbl -> SetDraftPipeline(This,pipeline,inputStage,inputIndex,outputStage,outputIndex,stateOwnerStage) ) 

#define IWinMLTextGenerationSpeculativeConfiguration_GetDraftPipeline(This,pipeline,inputStage,inputIndex,outputStage,outputIndex,stateOwnerStage)	\
    ( (This)->lpVtbl -> GetDraftPipeline(This,pipeline,inputStage,inputIndex,outputStage,outputIndex,stateOwnerStage) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationSpeculativeConfiguration_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextGenerationSpeculativeSupport_INTERFACE_DEFINED__
#define __IWinMLTextGenerationSpeculativeSupport_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationSpeculativeSupport */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationSpeculativeSupport;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("37825096-9132-47a6-8cc4-63a9d7d31909")
    IWinMLTextGenerationSpeculativeSupport : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetSpeculativeMethodSupport( 
            /* [in] */ WINML_TEXT_GENERATION_SPECULATIVE_METHOD method,
            /* [retval][out] */ WINML_TEXT_GENERATION_SPECULATIVE_METHOD_SUPPORT *support) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationSpeculativeSupportVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationSpeculativeSupport * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationSpeculativeSupport * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationSpeculativeSupport * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSpeculativeSupport, GetSpeculativeMethodSupport)
        HRESULT ( STDMETHODCALLTYPE *GetSpeculativeMethodSupport )( 
            IWinMLTextGenerationSpeculativeSupport * This,
            /* [in] */ WINML_TEXT_GENERATION_SPECULATIVE_METHOD method,
            /* [retval][out] */ WINML_TEXT_GENERATION_SPECULATIVE_METHOD_SUPPORT *support);
        
        END_INTERFACE
    } IWinMLTextGenerationSpeculativeSupportVtbl;

    interface IWinMLTextGenerationSpeculativeSupport
    {
        CONST_VTBL struct IWinMLTextGenerationSpeculativeSupportVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationSpeculativeSupport_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationSpeculativeSupport_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationSpeculativeSupport_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationSpeculativeSupport_GetSpeculativeMethodSupport(This,method,support)	\
    ( (This)->lpVtbl -> GetSpeculativeMethodSupport(This,method,support) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationSpeculativeSupport_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0013 */
/* [local] */ 

typedef struct WINML_TEXT_GENERATION_SPECULATIVE_STATISTICS
    {
    WINML_TEXT_GENERATION_SPECULATIVE_METHOD method;
    UINT32 verificationStepCount;
    UINT32 draftTokenCount;
    UINT32 acceptedDraftTokenCount;
    } 	WINML_TEXT_GENERATION_SPECULATIVE_STATISTICS;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0013_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0013_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationSpeculativeResult_INTERFACE_DEFINED__
#define __IWinMLTextGenerationSpeculativeResult_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationSpeculativeResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationSpeculativeResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("9a4f1c6e-3b7d-4e25-8f0a-2c6d5e9b1f47")
    IWinMLTextGenerationSpeculativeResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetSpeculativeStatistics( 
            /* [retval][out] */ WINML_TEXT_GENERATION_SPECULATIVE_STATISTICS *statistics) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationSpeculativeResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationSpeculativeResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationSpeculativeResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationSpeculativeResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationSpeculativeResult, GetSpeculativeStatistics)
        HRESULT ( STDMETHODCALLTYPE *GetSpeculativeStatistics )( 
            IWinMLTextGenerationSpeculativeResult * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_SPECULATIVE_STATISTICS *statistics);
        
        END_INTERFACE
    } IWinMLTextGenerationSpeculativeResultVtbl;

    interface IWinMLTextGenerationSpeculativeResult
    {
        CONST_VTBL struct IWinMLTextGenerationSpeculativeResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationSpeculativeResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationSpeculativeResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationSpeculativeResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationSpeculativeResult_GetSpeculativeStatistics(This,statistics)	\
    ( (This)->lpVtbl -> GetSpeculativeStatistics(This,statistics) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationSpeculativeResult_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0014 */
/* [local] */ 

typedef 
enum WINML_TEXT_GENERATION_WATERMARK_ALGORITHM
    {
        WINML_TEXT_GENERATION_WATERMARK_ALGORITHM_NONE	= 0,
        WINML_TEXT_GENERATION_WATERMARK_ALGORITHM_GUMBEL	= 1,
        WINML_TEXT_GENERATION_WATERMARK_ALGORITHM_DUAL_KEY_GUMBEL	= 2,
        WINML_TEXT_GENERATION_WATERMARK_ALGORITHM_SYNTHID	= 3
    } 	WINML_TEXT_GENERATION_WATERMARK_ALGORITHM;

typedef 
enum WINML_TEXT_GENERATION_WATERMARK_PRF
    {
        WINML_TEXT_GENERATION_WATERMARK_PRF_PHILOX4X32_10_V1	= 0
    } 	WINML_TEXT_GENERATION_WATERMARK_PRF;

typedef 
enum WINML_TEXT_GENERATION_WATERMARK_ENFORCEMENT
    {
        WINML_TEXT_GENERATION_WATERMARK_ENFORCEMENT_BEST_EFFORT	= 0,
        WINML_TEXT_GENERATION_WATERMARK_ENFORCEMENT_REQUIRED	= 1
    } 	WINML_TEXT_GENERATION_WATERMARK_ENFORCEMENT;

typedef 
enum WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE
    {
        WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE_SINGLE_TURN	= 0,
        WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE_NONE	= 1,
        WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE_ALL	= 2
    } 	WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE;

typedef struct WINML_TEXT_GENERATION_WATERMARK_OPTIONS
    {
    WINML_TEXT_GENERATION_WATERMARK_ALGORITHM algorithm;
    WINML_TEXT_GENERATION_WATERMARK_PRF prf;
    WINML_TEXT_GENERATION_WATERMARK_ENFORCEMENT enforcement;
    WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE contextScope;
    UINT64 key;
    UINT32 keyId;
    UINT32 contextWidth;
    float alpha;
    UINT32 maxContextHistory;
    UINT32 depth;
    } 	WINML_TEXT_GENERATION_WATERMARK_OPTIONS;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0014_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0014_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationWatermarkConfiguration_INTERFACE_DEFINED__
#define __IWinMLTextGenerationWatermarkConfiguration_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationWatermarkConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationWatermarkConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("3c6e9d2a-71b4-4f0e-a5d8-2e9b6f1c4a73")
    IWinMLTextGenerationWatermarkConfiguration : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetWatermarkOptions( 
            /* [in] */ const WINML_TEXT_GENERATION_WATERMARK_OPTIONS *options) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetWatermarkOptions( 
            /* [retval][out] */ WINML_TEXT_GENERATION_WATERMARK_OPTIONS *options) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationWatermarkConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationWatermarkConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationWatermarkConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationWatermarkConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationWatermarkConfiguration, SetWatermarkOptions)
        HRESULT ( STDMETHODCALLTYPE *SetWatermarkOptions )( 
            IWinMLTextGenerationWatermarkConfiguration * This,
            /* [in] */ const WINML_TEXT_GENERATION_WATERMARK_OPTIONS *options);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationWatermarkConfiguration, GetWatermarkOptions)
        HRESULT ( STDMETHODCALLTYPE *GetWatermarkOptions )( 
            IWinMLTextGenerationWatermarkConfiguration * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_WATERMARK_OPTIONS *options);
        
        END_INTERFACE
    } IWinMLTextGenerationWatermarkConfigurationVtbl;

    interface IWinMLTextGenerationWatermarkConfiguration
    {
        CONST_VTBL struct IWinMLTextGenerationWatermarkConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationWatermarkConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationWatermarkConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationWatermarkConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationWatermarkConfiguration_SetWatermarkOptions(This,options)	\
    ( (This)->lpVtbl -> SetWatermarkOptions(This,options) ) 

#define IWinMLTextGenerationWatermarkConfiguration_GetWatermarkOptions(This,options)	\
    ( (This)->lpVtbl -> GetWatermarkOptions(This,options) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationWatermarkConfiguration_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0015 */
/* [local] */ 

typedef struct WINML_TEXT_GENERATION_WATERMARK_STATISTICS
    {
    WINML_TEXT_GENERATION_WATERMARK_ALGORITHM algorithm;
    WINML_TEXT_GENERATION_WATERMARK_PRF prf;
    WINML_TEXT_GENERATION_WATERMARK_CONTEXT_SCOPE contextScope;
    UINT32 keyId;
    UINT32 contextWidth;
    float alpha;
    UINT32 generatedTokenCount;
    UINT32 watermarkedTokenCount;
    UINT32 secondaryKeyTokenCount;
    UINT32 repeatedContextTokenCount;
    UINT32 partialContextTokenCount;
    UINT32 greedyTokenCount;
    UINT32 otherUnwatermarkedTokenCount;
    UINT32 depth;
    } 	WINML_TEXT_GENERATION_WATERMARK_STATISTICS;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0015_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0015_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationWatermarkResult_INTERFACE_DEFINED__
#define __IWinMLTextGenerationWatermarkResult_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationWatermarkResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationWatermarkResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("b84f2e17-5d9a-4c63-8e1b-6a0f3d7c2e95")
    IWinMLTextGenerationWatermarkResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetWatermarkStatistics( 
            /* [retval][out] */ WINML_TEXT_GENERATION_WATERMARK_STATISTICS *statistics) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationWatermarkResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationWatermarkResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationWatermarkResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationWatermarkResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationWatermarkResult, GetWatermarkStatistics)
        HRESULT ( STDMETHODCALLTYPE *GetWatermarkStatistics )( 
            IWinMLTextGenerationWatermarkResult * This,
            /* [retval][out] */ WINML_TEXT_GENERATION_WATERMARK_STATISTICS *statistics);
        
        END_INTERFACE
    } IWinMLTextGenerationWatermarkResultVtbl;

    interface IWinMLTextGenerationWatermarkResult
    {
        CONST_VTBL struct IWinMLTextGenerationWatermarkResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationWatermarkResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationWatermarkResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationWatermarkResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationWatermarkResult_GetWatermarkStatistics(This,statistics)	\
    ( (This)->lpVtbl -> GetWatermarkStatistics(This,statistics) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationWatermarkResult_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTextGenerationTask_0000_0016 */
/* [local] */ 

typedef struct WINML_TEXT_GENERATION_WATERMARK_DETECTION
    {
    UINT32 tokenCount;
    UINT32 scoredTokenCount;
    double score;
    double pValue;
    } 	WINML_TEXT_GENERATION_WATERMARK_DETECTION;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0016_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTextGenerationTask_0000_0016_v0_0_s_ifspec;

#ifndef __IWinMLTextGenerationWatermarkDetector_INTERFACE_DEFINED__
#define __IWinMLTextGenerationWatermarkDetector_INTERFACE_DEFINED__

/* interface IWinMLTextGenerationWatermarkDetector */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextGenerationWatermarkDetector;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("bb763a50-51f2-4a7b-b241-ccee47e3a17a")
    IWinMLTextGenerationWatermarkDetector : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE DetectWatermark( 
            /* [in] */ const WINML_TEXT_GENERATION_WATERMARK_OPTIONS *options,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][unique][in] */ const UINT32 *tokenIds,
            /* [out] */ WINML_TEXT_GENERATION_WATERMARK_DETECTION *detection) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextGenerationWatermarkDetectorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextGenerationWatermarkDetector * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextGenerationWatermarkDetector * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextGenerationWatermarkDetector * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextGenerationWatermarkDetector, DetectWatermark)
        HRESULT ( STDMETHODCALLTYPE *DetectWatermark )( 
            IWinMLTextGenerationWatermarkDetector * This,
            /* [in] */ const WINML_TEXT_GENERATION_WATERMARK_OPTIONS *options,
            /* [in] */ UINT32 tokenCount,
            /* [size_is][unique][in] */ const UINT32 *tokenIds,
            /* [out] */ WINML_TEXT_GENERATION_WATERMARK_DETECTION *detection);
        
        END_INTERFACE
    } IWinMLTextGenerationWatermarkDetectorVtbl;

    interface IWinMLTextGenerationWatermarkDetector
    {
        CONST_VTBL struct IWinMLTextGenerationWatermarkDetectorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextGenerationWatermarkDetector_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextGenerationWatermarkDetector_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextGenerationWatermarkDetector_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextGenerationWatermarkDetector_DetectWatermark(This,options,tokenCount,tokenIds,detection)	\
    ( (This)->lpVtbl -> DetectWatermark(This,options,tokenCount,tokenIds,detection) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextGenerationWatermarkDetector_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


