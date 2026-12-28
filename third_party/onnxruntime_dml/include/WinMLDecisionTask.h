

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for C:\__w\1\s\src\runtime\WinMLTasks\idl\WinMLDecisionTask.idl:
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

#ifndef __WinMLDecisionTask_h__
#define __WinMLDecisionTask_h__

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

#ifndef __IWinMLDecisionResult_FWD_DEFINED__
#define __IWinMLDecisionResult_FWD_DEFINED__
typedef interface IWinMLDecisionResult IWinMLDecisionResult;

#endif 	/* __IWinMLDecisionResult_FWD_DEFINED__ */


#ifndef __IWinMLDecisionSession_FWD_DEFINED__
#define __IWinMLDecisionSession_FWD_DEFINED__
typedef interface IWinMLDecisionSession IWinMLDecisionSession;

#endif 	/* __IWinMLDecisionSession_FWD_DEFINED__ */


#ifndef __IWinMLDecisionTask_FWD_DEFINED__
#define __IWinMLDecisionTask_FWD_DEFINED__
typedef interface IWinMLDecisionTask IWinMLDecisionTask;

#endif 	/* __IWinMLDecisionTask_FWD_DEFINED__ */


#ifndef __IWinMLDecisionTaskFactory_FWD_DEFINED__
#define __IWinMLDecisionTaskFactory_FWD_DEFINED__
typedef interface IWinMLDecisionTaskFactory IWinMLDecisionTaskFactory;

#endif 	/* __IWinMLDecisionTaskFactory_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLRuntime.h"
#include "WinMLTokenizer.h"
#include "WinMLTasksRuntime.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLDecisionTask_0000_0000 */
/* [local] */ 

#include <WinMLRuntime.h>
#include <WinMLTokenizer.h>
#include <WinMLTasksRuntime.h>







typedef 
enum WINML_DECISION_QUESTION_KIND
    {
        WINML_DECISION_QUESTION_KIND_CHOICE	= 0,
        WINML_DECISION_QUESTION_KIND_SCORE	= 1,
        WINML_DECISION_QUESTION_KIND_YES_NO	= 2
    } 	WINML_DECISION_QUESTION_KIND;

typedef struct WINML_DECISION_OPTION
    {
    /* [unique][string] */ LPCWSTR label;
    /* [unique][string] */ LPCWSTR description;
    } 	WINML_DECISION_OPTION;

typedef 
enum WINML_DECISION_QUESTION_FIELDS
    {
        WINML_DECISION_QUESTION_FIELDS_NONE	= 0,
        WINML_DECISION_QUESTION_FIELDS_ACT_THRESHOLD	= 0x1,
        WINML_DECISION_QUESTION_FIELDS_ALL	= 0x1
    } 	WINML_DECISION_QUESTION_FIELDS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_DECISION_QUESTION_FIELDS);
typedef struct WINML_DECISION_QUESTION
    {
    WINML_DECISION_QUESTION_FIELDS presentFields;
    WINML_DECISION_QUESTION_KIND kind;
    /* [string] */ LPCWSTR instructions;
    UINT32 optionCount;
    /* [unique][size_is] */ const WINML_DECISION_OPTION *options;
    float actThreshold;
    } 	WINML_DECISION_QUESTION;

typedef struct WINML_DECISION_REQUEST
    {
    /* [string] */ LPCWSTR state;
    UINT32 questionCount;
    /* [size_is] */ const WINML_DECISION_QUESTION *questions;
    } 	WINML_DECISION_REQUEST;

typedef 
enum WINML_DECISION_RECOMMENDATION
    {
        WINML_DECISION_RECOMMENDATION_ACT	= 0,
        WINML_DECISION_RECOMMENDATION_ESCALATE	= 1
    } 	WINML_DECISION_RECOMMENDATION;

typedef struct WINML_DECISION_ANSWER
    {
    WINML_DECISION_QUESTION_KIND kind;
    UINT32 optionCount;
    UINT32 selectedOption;
    float confidence;
    float distributionConfidence;
    float expectedScore;
    float actProbability;
    WINML_DECISION_RECOMMENDATION recommendation;
    } 	WINML_DECISION_ANSWER;

typedef struct WINML_DECISION_CAPABILITIES
    {
    UINT32 maximumOptionsPerQuestion;
    BOOL calibrated;
    } 	WINML_DECISION_CAPABILITIES;



extern RPC_IF_HANDLE __MIDL_itf_WinMLDecisionTask_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLDecisionTask_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLDecisionResult_INTERFACE_DEFINED__
#define __IWinMLDecisionResult_INTERFACE_DEFINED__

/* interface IWinMLDecisionResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLDecisionResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("e3ef04d2-61e7-47a2-a41b-fce6f9f59bc8")
    IWinMLDecisionResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetAnswerCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetAnswer( 
            /* [in] */ UINT32 index,
            /* [out] */ WINML_DECISION_ANSWER *answer) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetProbabilities( 
            /* [in] */ UINT32 index,
            /* [in] */ UINT32 capacity,
            /* [size_is][out] */ float *probabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetInputTokenCount( 
            /* [retval][out] */ UINT64 *tokenCount) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLDecisionResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLDecisionResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLDecisionResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLDecisionResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionResult, GetAnswerCount)
        HRESULT ( STDMETHODCALLTYPE *GetAnswerCount )( 
            IWinMLDecisionResult * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionResult, GetAnswer)
        HRESULT ( STDMETHODCALLTYPE *GetAnswer )( 
            IWinMLDecisionResult * This,
            /* [in] */ UINT32 index,
            /* [out] */ WINML_DECISION_ANSWER *answer);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionResult, GetProbabilities)
        HRESULT ( STDMETHODCALLTYPE *GetProbabilities )( 
            IWinMLDecisionResult * This,
            /* [in] */ UINT32 index,
            /* [in] */ UINT32 capacity,
            /* [size_is][out] */ float *probabilities);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionResult, GetInputTokenCount)
        HRESULT ( STDMETHODCALLTYPE *GetInputTokenCount )( 
            IWinMLDecisionResult * This,
            /* [retval][out] */ UINT64 *tokenCount);
        
        END_INTERFACE
    } IWinMLDecisionResultVtbl;

    interface IWinMLDecisionResult
    {
        CONST_VTBL struct IWinMLDecisionResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLDecisionResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLDecisionResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLDecisionResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLDecisionResult_GetAnswerCount(This,count)	\
    ( (This)->lpVtbl -> GetAnswerCount(This,count) ) 

#define IWinMLDecisionResult_GetAnswer(This,index,answer)	\
    ( (This)->lpVtbl -> GetAnswer(This,index,answer) ) 

#define IWinMLDecisionResult_GetProbabilities(This,index,capacity,probabilities)	\
    ( (This)->lpVtbl -> GetProbabilities(This,index,capacity,probabilities) ) 

#define IWinMLDecisionResult_GetInputTokenCount(This,tokenCount)	\
    ( (This)->lpVtbl -> GetInputTokenCount(This,tokenCount) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLDecisionResult_INTERFACE_DEFINED__ */


#ifndef __IWinMLDecisionSession_INTERFACE_DEFINED__
#define __IWinMLDecisionSession_INTERFACE_DEFINED__

/* interface IWinMLDecisionSession */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLDecisionSession;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("21f65408-39b3-4244-85f1-ad0707fbafcb")
    IWinMLDecisionSession : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetCapabilities( 
            /* [out] */ WINML_DECISION_CAPABILITIES *capabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Decide( 
            /* [in] */ const WINML_DECISION_REQUEST *request,
            /* [unique][in] */ IWinMLCancellationSource *cancellation,
            /* [out] */ IWinMLDecisionResult **result) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLDecisionSessionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLDecisionSession * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLDecisionSession * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLDecisionSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionSession, GetCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetCapabilities )( 
            IWinMLDecisionSession * This,
            /* [out] */ WINML_DECISION_CAPABILITIES *capabilities);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionSession, Decide)
        HRESULT ( STDMETHODCALLTYPE *Decide )( 
            IWinMLDecisionSession * This,
            /* [in] */ const WINML_DECISION_REQUEST *request,
            /* [unique][in] */ IWinMLCancellationSource *cancellation,
            /* [out] */ IWinMLDecisionResult **result);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionSession, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLDecisionSession * This);
        
        END_INTERFACE
    } IWinMLDecisionSessionVtbl;

    interface IWinMLDecisionSession
    {
        CONST_VTBL struct IWinMLDecisionSessionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLDecisionSession_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLDecisionSession_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLDecisionSession_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLDecisionSession_GetCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetCapabilities(This,capabilities) ) 

#define IWinMLDecisionSession_Decide(This,request,cancellation,result)	\
    ( (This)->lpVtbl -> Decide(This,request,cancellation,result) ) 

#define IWinMLDecisionSession_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLDecisionSession_INTERFACE_DEFINED__ */


#ifndef __IWinMLDecisionTask_INTERFACE_DEFINED__
#define __IWinMLDecisionTask_INTERFACE_DEFINED__

/* interface IWinMLDecisionTask */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLDecisionTask;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("18856433-4413-4ae1-8291-ab62cd3908ea")
    IWinMLDecisionTask : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetCapabilities( 
            /* [out] */ WINML_DECISION_CAPABILITIES *capabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateSession( 
            /* [retval][out] */ IWinMLDecisionSession **session) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLDecisionTaskVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLDecisionTask * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLDecisionTask * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLDecisionTask * This);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionTask, GetCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetCapabilities )( 
            IWinMLDecisionTask * This,
            /* [out] */ WINML_DECISION_CAPABILITIES *capabilities);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionTask, CreateSession)
        HRESULT ( STDMETHODCALLTYPE *CreateSession )( 
            IWinMLDecisionTask * This,
            /* [retval][out] */ IWinMLDecisionSession **session);
        
        END_INTERFACE
    } IWinMLDecisionTaskVtbl;

    interface IWinMLDecisionTask
    {
        CONST_VTBL struct IWinMLDecisionTaskVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLDecisionTask_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLDecisionTask_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLDecisionTask_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLDecisionTask_GetCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetCapabilities(This,capabilities) ) 

#define IWinMLDecisionTask_CreateSession(This,session)	\
    ( (This)->lpVtbl -> CreateSession(This,session) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLDecisionTask_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLDecisionTask_0000_0003 */
/* [local] */ 

typedef 
enum WINML_DECISION_MODEL_OPTION_FIELDS
    {
        WINML_DECISION_MODEL_OPTION_FIELDS_NONE	= 0,
        WINML_DECISION_MODEL_OPTION_FIELDS_COMPILED_PROGRAM_DIRECTORY	= 0x1,
        WINML_DECISION_MODEL_OPTION_FIELDS_COMPILED_PROGRAM_STORAGE	= 0x2
    } 	WINML_DECISION_MODEL_OPTION_FIELDS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_DECISION_MODEL_OPTION_FIELDS);
typedef struct WINML_DECISION_MODEL_OPTIONS
    {
    WINML_DECISION_MODEL_OPTION_FIELDS presentFields;
    /* [unique][string] */ LPCWSTR compiledProgramDirectory;
    WINML_COMPILED_PROGRAM_STORAGE compiledProgramStorage;
    } 	WINML_DECISION_MODEL_OPTIONS;



extern RPC_IF_HANDLE __MIDL_itf_WinMLDecisionTask_0000_0003_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLDecisionTask_0000_0003_v0_0_s_ifspec;

#ifndef __IWinMLDecisionTaskFactory_INTERFACE_DEFINED__
#define __IWinMLDecisionTaskFactory_INTERFACE_DEFINED__

/* interface IWinMLDecisionTaskFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLDecisionTaskFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a87f6ca1-2a69-43ac-baa2-56c6508d8edd")
    IWinMLDecisionTaskFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateDecisionTaskFromModel( 
            /* [in] */ IWinMLExecutionTarget *target,
            /* [unique][in] */ IWinMLTokenizer *tokenizer,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ const WINML_DECISION_MODEL_OPTIONS *options,
            /* [retval][out] */ IWinMLDecisionTask **task) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLDecisionTaskFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLDecisionTaskFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLDecisionTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLDecisionTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLDecisionTaskFactory, CreateDecisionTaskFromModel)
        HRESULT ( STDMETHODCALLTYPE *CreateDecisionTaskFromModel )( 
            IWinMLDecisionTaskFactory * This,
            /* [in] */ IWinMLExecutionTarget *target,
            /* [unique][in] */ IWinMLTokenizer *tokenizer,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ const WINML_DECISION_MODEL_OPTIONS *options,
            /* [retval][out] */ IWinMLDecisionTask **task);
        
        END_INTERFACE
    } IWinMLDecisionTaskFactoryVtbl;

    interface IWinMLDecisionTaskFactory
    {
        CONST_VTBL struct IWinMLDecisionTaskFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLDecisionTaskFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLDecisionTaskFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLDecisionTaskFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLDecisionTaskFactory_CreateDecisionTaskFromModel(This,target,tokenizer,model,options,task)	\
    ( (This)->lpVtbl -> CreateDecisionTaskFromModel(This,target,tokenizer,model,options,task) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLDecisionTaskFactory_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


