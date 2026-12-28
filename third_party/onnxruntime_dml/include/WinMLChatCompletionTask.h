

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for C:\__w\1\s\src\runtime\WinMLTasks\idl\WinMLChatCompletionTask.idl:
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

#ifndef __WinMLChatCompletionTask_h__
#define __WinMLChatCompletionTask_h__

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

#ifndef __IWinMLChatCompletionTaskFactory_FWD_DEFINED__
#define __IWinMLChatCompletionTaskFactory_FWD_DEFINED__
typedef interface IWinMLChatCompletionTaskFactory IWinMLChatCompletionTaskFactory;

#endif 	/* __IWinMLChatCompletionTaskFactory_FWD_DEFINED__ */


#ifndef __IWinMLChatCompletionTask_FWD_DEFINED__
#define __IWinMLChatCompletionTask_FWD_DEFINED__
typedef interface IWinMLChatCompletionTask IWinMLChatCompletionTask;

#endif 	/* __IWinMLChatCompletionTask_FWD_DEFINED__ */


#ifndef __IWinMLChatCompletionSession_FWD_DEFINED__
#define __IWinMLChatCompletionSession_FWD_DEFINED__
typedef interface IWinMLChatCompletionSession IWinMLChatCompletionSession;

#endif 	/* __IWinMLChatCompletionSession_FWD_DEFINED__ */


#ifndef __IWinMLChatCompletionPullStream_FWD_DEFINED__
#define __IWinMLChatCompletionPullStream_FWD_DEFINED__
typedef interface IWinMLChatCompletionPullStream IWinMLChatCompletionPullStream;

#endif 	/* __IWinMLChatCompletionPullStream_FWD_DEFINED__ */


#ifndef __IWinMLChatCompletionResult_FWD_DEFINED__
#define __IWinMLChatCompletionResult_FWD_DEFINED__
typedef interface IWinMLChatCompletionResult IWinMLChatCompletionResult;

#endif 	/* __IWinMLChatCompletionResult_FWD_DEFINED__ */


#ifndef __IWinMLChatCompletionEventProvenance_FWD_DEFINED__
#define __IWinMLChatCompletionEventProvenance_FWD_DEFINED__
typedef interface IWinMLChatCompletionEventProvenance IWinMLChatCompletionEventProvenance;

#endif 	/* __IWinMLChatCompletionEventProvenance_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLTokenizer.h"
#include "WinMLConversation.h"
#include "WinMLTextGenerationTask.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLChatCompletionTask_0000_0000 */
/* [local] */ 

#include <WinMLTokenizer.h>
#include <WinMLConversation.h>















typedef 
enum WINML_CHAT_COMPLETION_FINISH_REASON
    {
        WINML_CHAT_COMPLETION_FINISH_REASON_EOS_TOKEN	= 0,
        WINML_CHAT_COMPLETION_FINISH_REASON_STOP_TOKEN	= 1,
        WINML_CHAT_COMPLETION_FINISH_REASON_MAX_TOKENS	= 2,
        WINML_CHAT_COMPLETION_FINISH_REASON_SEQUENCE_CAPACITY	= 3,
        WINML_CHAT_COMPLETION_FINISH_REASON_CANCELED	= 4,
        WINML_CHAT_COMPLETION_FINISH_REASON_ERROR	= 5,
        WINML_CHAT_COMPLETION_FINISH_REASON_ADDITIONAL_STOP	= 6
    } 	WINML_CHAT_COMPLETION_FINISH_REASON;

typedef 
enum WINML_CHAT_COMPLETION_READ_STATUS
    {
        WINML_CHAT_COMPLETION_READ_STATUS_EVENT	= 0,
        WINML_CHAT_COMPLETION_READ_STATUS_COMPLETED	= 1
    } 	WINML_CHAT_COMPLETION_READ_STATUS;

typedef 
enum WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE
    {
        WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE_FULL_PREFILL	= 0,
        WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE_REUSED_PREFIX	= 1,
        WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE_NOT_EVALUATED	= 2,
        WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE_UNKNOWN	= 3
    } 	WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE;

typedef struct WINML_CHAT_COMPLETION_PROMPT_CACHE
    {
    WINML_CHAT_COMPLETION_PROMPT_CACHE_MODE mode;
    UINT32 promptTokenCount;
    UINT32 cachedPromptTokenCount;
    UINT32 prefilledPromptTokenCount;
    } 	WINML_CHAT_COMPLETION_PROMPT_CACHE;

typedef struct WINML_CHAT_MEDIA_BINDING
    {
    UINT32 messageIndex;
    UINT32 contentPartIndex;
    IWinMLTensor *tensor;
    } 	WINML_CHAT_MEDIA_BINDING;



extern RPC_IF_HANDLE __MIDL_itf_WinMLChatCompletionTask_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLChatCompletionTask_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLChatCompletionTaskFactory_INTERFACE_DEFINED__
#define __IWinMLChatCompletionTaskFactory_INTERFACE_DEFINED__

/* interface IWinMLChatCompletionTaskFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLChatCompletionTaskFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a9862625-4169-44fa-a753-eb8fb375ac82")
    IWinMLChatCompletionTaskFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateChatCompletionTask( 
            /* [in] */ IWinMLTokenizer *tokenizer,
            /* [retval][out] */ IWinMLChatCompletionTask **task) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLChatCompletionTaskFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLChatCompletionTaskFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLChatCompletionTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLChatCompletionTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionTaskFactory, CreateChatCompletionTask)
        HRESULT ( STDMETHODCALLTYPE *CreateChatCompletionTask )( 
            IWinMLChatCompletionTaskFactory * This,
            /* [in] */ IWinMLTokenizer *tokenizer,
            /* [retval][out] */ IWinMLChatCompletionTask **task);
        
        END_INTERFACE
    } IWinMLChatCompletionTaskFactoryVtbl;

    interface IWinMLChatCompletionTaskFactory
    {
        CONST_VTBL struct IWinMLChatCompletionTaskFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLChatCompletionTaskFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLChatCompletionTaskFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLChatCompletionTaskFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLChatCompletionTaskFactory_CreateChatCompletionTask(This,tokenizer,task)	\
    ( (This)->lpVtbl -> CreateChatCompletionTask(This,tokenizer,task) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLChatCompletionTaskFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLChatCompletionTask_INTERFACE_DEFINED__
#define __IWinMLChatCompletionTask_INTERFACE_DEFINED__

/* interface IWinMLChatCompletionTask */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLChatCompletionTask;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d316e3c4-f994-4923-a0b7-a7ae051fbdf2")
    IWinMLChatCompletionTask : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetTokenizer( 
            /* [retval][out] */ IWinMLTokenizer **tokenizer) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateSession( 
            /* [in] */ IWinMLTextGenerationSession *textGenerationSession,
            /* [retval][out] */ IWinMLChatCompletionSession **session) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLChatCompletionTaskVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLChatCompletionTask * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLChatCompletionTask * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLChatCompletionTask * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionTask, GetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *GetTokenizer )( 
            IWinMLChatCompletionTask * This,
            /* [retval][out] */ IWinMLTokenizer **tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionTask, CreateSession)
        HRESULT ( STDMETHODCALLTYPE *CreateSession )( 
            IWinMLChatCompletionTask * This,
            /* [in] */ IWinMLTextGenerationSession *textGenerationSession,
            /* [retval][out] */ IWinMLChatCompletionSession **session);
        
        END_INTERFACE
    } IWinMLChatCompletionTaskVtbl;

    interface IWinMLChatCompletionTask
    {
        CONST_VTBL struct IWinMLChatCompletionTaskVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLChatCompletionTask_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLChatCompletionTask_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLChatCompletionTask_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLChatCompletionTask_GetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> GetTokenizer(This,tokenizer) ) 

#define IWinMLChatCompletionTask_CreateSession(This,textGenerationSession,session)	\
    ( (This)->lpVtbl -> CreateSession(This,textGenerationSession,session) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLChatCompletionTask_INTERFACE_DEFINED__ */


#ifndef __IWinMLChatCompletionSession_INTERFACE_DEFINED__
#define __IWinMLChatCompletionSession_INTERFACE_DEFINED__

/* interface IWinMLChatCompletionSession */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLChatCompletionSession;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("5220796d-7ee9-4999-bcde-a4d5b2fc5585")
    IWinMLChatCompletionSession : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetTextGenerationSession( 
            /* [retval][out] */ IWinMLTextGenerationSession **session) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Generate( 
            /* [in] */ const WINML_CONVERSATION_REQUEST *request,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLChatCompletionPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetMediaEncoder( 
            /* [unique][in] */ IWinMLMediaEncoder *encoder) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetMediaEncoder( 
            /* [retval][out] */ IWinMLMediaEncoder **encoder) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GenerateWithMedia( 
            /* [in] */ const WINML_CONVERSATION_REQUEST *request,
            /* [in] */ UINT32 bindingCount,
            /* [size_is][unique][in] */ const WINML_CHAT_MEDIA_BINDING *bindings,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLChatCompletionPullStream **stream) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLChatCompletionSessionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLChatCompletionSession * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLChatCompletionSession * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLChatCompletionSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionSession, GetTextGenerationSession)
        HRESULT ( STDMETHODCALLTYPE *GetTextGenerationSession )( 
            IWinMLChatCompletionSession * This,
            /* [retval][out] */ IWinMLTextGenerationSession **session);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionSession, Generate)
        HRESULT ( STDMETHODCALLTYPE *Generate )( 
            IWinMLChatCompletionSession * This,
            /* [in] */ const WINML_CONVERSATION_REQUEST *request,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLChatCompletionPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionSession, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLChatCompletionSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionSession, SetMediaEncoder)
        HRESULT ( STDMETHODCALLTYPE *SetMediaEncoder )( 
            IWinMLChatCompletionSession * This,
            /* [unique][in] */ IWinMLMediaEncoder *encoder);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionSession, GetMediaEncoder)
        HRESULT ( STDMETHODCALLTYPE *GetMediaEncoder )( 
            IWinMLChatCompletionSession * This,
            /* [retval][out] */ IWinMLMediaEncoder **encoder);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionSession, GenerateWithMedia)
        HRESULT ( STDMETHODCALLTYPE *GenerateWithMedia )( 
            IWinMLChatCompletionSession * This,
            /* [in] */ const WINML_CONVERSATION_REQUEST *request,
            /* [in] */ UINT32 bindingCount,
            /* [size_is][unique][in] */ const WINML_CHAT_MEDIA_BINDING *bindings,
            /* [in] */ IWinMLTextGenerationOptions *options,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLChatCompletionPullStream **stream);
        
        END_INTERFACE
    } IWinMLChatCompletionSessionVtbl;

    interface IWinMLChatCompletionSession
    {
        CONST_VTBL struct IWinMLChatCompletionSessionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLChatCompletionSession_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLChatCompletionSession_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLChatCompletionSession_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLChatCompletionSession_GetTextGenerationSession(This,session)	\
    ( (This)->lpVtbl -> GetTextGenerationSession(This,session) ) 

#define IWinMLChatCompletionSession_Generate(This,request,options,cancellation,stream)	\
    ( (This)->lpVtbl -> Generate(This,request,options,cancellation,stream) ) 

#define IWinMLChatCompletionSession_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#define IWinMLChatCompletionSession_SetMediaEncoder(This,encoder)	\
    ( (This)->lpVtbl -> SetMediaEncoder(This,encoder) ) 

#define IWinMLChatCompletionSession_GetMediaEncoder(This,encoder)	\
    ( (This)->lpVtbl -> GetMediaEncoder(This,encoder) ) 

#define IWinMLChatCompletionSession_GenerateWithMedia(This,request,bindingCount,bindings,options,cancellation,stream)	\
    ( (This)->lpVtbl -> GenerateWithMedia(This,request,bindingCount,bindings,options,cancellation,stream) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLChatCompletionSession_INTERFACE_DEFINED__ */


#ifndef __IWinMLChatCompletionPullStream_INTERFACE_DEFINED__
#define __IWinMLChatCompletionPullStream_INTERFACE_DEFINED__

/* interface IWinMLChatCompletionPullStream */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLChatCompletionPullStream;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("1dde0af6-e1e4-4d06-ac96-687b8d47b39e")
    IWinMLChatCompletionPullStream : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE ReadNext( 
            /* [out] */ WINML_CHAT_COMPLETION_READ_STATUS *readStatus,
            /* [out] */ IWinMLConversationOutputEvent **event) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetResult( 
            /* [retval][out] */ IWinMLChatCompletionResult **result) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetFormatResult( 
            /* [retval][out] */ IWinMLConversationFormatResult **result) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputParser( 
            /* [retval][out] */ IWinMLConversationOutputParser **parser) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetConstraint( 
            /* [out] */ WINML_CONVERSATION_CONSTRAINT_PRESENCE *presence,
            /* [out] */ IWinMLTokenConstraint **constraint) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTextGenerationStream( 
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLChatCompletionPullStreamVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLChatCompletionPullStream * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLChatCompletionPullStream * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLChatCompletionPullStream * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, ReadNext)
        HRESULT ( STDMETHODCALLTYPE *ReadNext )( 
            IWinMLChatCompletionPullStream * This,
            /* [out] */ WINML_CHAT_COMPLETION_READ_STATUS *readStatus,
            /* [out] */ IWinMLConversationOutputEvent **event);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, GetResult)
        HRESULT ( STDMETHODCALLTYPE *GetResult )( 
            IWinMLChatCompletionPullStream * This,
            /* [retval][out] */ IWinMLChatCompletionResult **result);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLChatCompletionPullStream * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, GetFormatResult)
        HRESULT ( STDMETHODCALLTYPE *GetFormatResult )( 
            IWinMLChatCompletionPullStream * This,
            /* [retval][out] */ IWinMLConversationFormatResult **result);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, GetOutputParser)
        HRESULT ( STDMETHODCALLTYPE *GetOutputParser )( 
            IWinMLChatCompletionPullStream * This,
            /* [retval][out] */ IWinMLConversationOutputParser **parser);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, GetConstraint)
        HRESULT ( STDMETHODCALLTYPE *GetConstraint )( 
            IWinMLChatCompletionPullStream * This,
            /* [out] */ WINML_CONVERSATION_CONSTRAINT_PRESENCE *presence,
            /* [out] */ IWinMLTokenConstraint **constraint);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionPullStream, GetTextGenerationStream)
        HRESULT ( STDMETHODCALLTYPE *GetTextGenerationStream )( 
            IWinMLChatCompletionPullStream * This,
            /* [retval][out] */ IWinMLTextGenerationPullStream **stream);
        
        END_INTERFACE
    } IWinMLChatCompletionPullStreamVtbl;

    interface IWinMLChatCompletionPullStream
    {
        CONST_VTBL struct IWinMLChatCompletionPullStreamVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLChatCompletionPullStream_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLChatCompletionPullStream_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLChatCompletionPullStream_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLChatCompletionPullStream_ReadNext(This,readStatus,event)	\
    ( (This)->lpVtbl -> ReadNext(This,readStatus,event) ) 

#define IWinMLChatCompletionPullStream_GetResult(This,result)	\
    ( (This)->lpVtbl -> GetResult(This,result) ) 

#define IWinMLChatCompletionPullStream_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#define IWinMLChatCompletionPullStream_GetFormatResult(This,result)	\
    ( (This)->lpVtbl -> GetFormatResult(This,result) ) 

#define IWinMLChatCompletionPullStream_GetOutputParser(This,parser)	\
    ( (This)->lpVtbl -> GetOutputParser(This,parser) ) 

#define IWinMLChatCompletionPullStream_GetConstraint(This,presence,constraint)	\
    ( (This)->lpVtbl -> GetConstraint(This,presence,constraint) ) 

#define IWinMLChatCompletionPullStream_GetTextGenerationStream(This,stream)	\
    ( (This)->lpVtbl -> GetTextGenerationStream(This,stream) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLChatCompletionPullStream_INTERFACE_DEFINED__ */


#ifndef __IWinMLChatCompletionResult_INTERFACE_DEFINED__
#define __IWinMLChatCompletionResult_INTERFACE_DEFINED__

/* interface IWinMLChatCompletionResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLChatCompletionResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("db097042-aba4-49a6-8776-41674eea2ebd")
    IWinMLChatCompletionResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetContent( 
            /* [string][out] */ LPCWSTR *content) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetReasoningContent( 
            /* [string][out] */ LPCWSTR *reasoningContent) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetToolCallCount( 
            /* [retval][out] */ UINT32 *toolCallCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetToolCall( 
            /* [in] */ UINT32 toolCallIndex,
            /* [string][out] */ LPCWSTR *callId,
            /* [string][out] */ LPCWSTR *toolName,
            /* [string][out] */ LPCWSTR *argumentsJson) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTokenCounts( 
            /* [out] */ UINT32 *promptTokenCount,
            /* [out] */ UINT32 *completionTokenCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetFinishReason( 
            /* [retval][out] */ WINML_CHAT_COMPLETION_FINISH_REASON *reason) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetErrorCode( 
            /* [retval][out] */ HRESULT *errorCode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTextGenerationResult( 
            /* [retval][out] */ IWinMLTextGenerationResult **result) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPromptCacheUse( 
            /* [retval][out] */ WINML_CHAT_COMPLETION_PROMPT_CACHE *cacheUse) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLChatCompletionResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLChatCompletionResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLChatCompletionResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLChatCompletionResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetContent)
        HRESULT ( STDMETHODCALLTYPE *GetContent )( 
            IWinMLChatCompletionResult * This,
            /* [string][out] */ LPCWSTR *content);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetReasoningContent)
        HRESULT ( STDMETHODCALLTYPE *GetReasoningContent )( 
            IWinMLChatCompletionResult * This,
            /* [string][out] */ LPCWSTR *reasoningContent);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetToolCallCount)
        HRESULT ( STDMETHODCALLTYPE *GetToolCallCount )( 
            IWinMLChatCompletionResult * This,
            /* [retval][out] */ UINT32 *toolCallCount);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetToolCall)
        HRESULT ( STDMETHODCALLTYPE *GetToolCall )( 
            IWinMLChatCompletionResult * This,
            /* [in] */ UINT32 toolCallIndex,
            /* [string][out] */ LPCWSTR *callId,
            /* [string][out] */ LPCWSTR *toolName,
            /* [string][out] */ LPCWSTR *argumentsJson);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetTokenCounts)
        HRESULT ( STDMETHODCALLTYPE *GetTokenCounts )( 
            IWinMLChatCompletionResult * This,
            /* [out] */ UINT32 *promptTokenCount,
            /* [out] */ UINT32 *completionTokenCount);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetFinishReason)
        HRESULT ( STDMETHODCALLTYPE *GetFinishReason )( 
            IWinMLChatCompletionResult * This,
            /* [retval][out] */ WINML_CHAT_COMPLETION_FINISH_REASON *reason);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetErrorCode)
        HRESULT ( STDMETHODCALLTYPE *GetErrorCode )( 
            IWinMLChatCompletionResult * This,
            /* [retval][out] */ HRESULT *errorCode);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetTextGenerationResult)
        HRESULT ( STDMETHODCALLTYPE *GetTextGenerationResult )( 
            IWinMLChatCompletionResult * This,
            /* [retval][out] */ IWinMLTextGenerationResult **result);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionResult, GetPromptCacheUse)
        HRESULT ( STDMETHODCALLTYPE *GetPromptCacheUse )( 
            IWinMLChatCompletionResult * This,
            /* [retval][out] */ WINML_CHAT_COMPLETION_PROMPT_CACHE *cacheUse);
        
        END_INTERFACE
    } IWinMLChatCompletionResultVtbl;

    interface IWinMLChatCompletionResult
    {
        CONST_VTBL struct IWinMLChatCompletionResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLChatCompletionResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLChatCompletionResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLChatCompletionResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLChatCompletionResult_GetContent(This,content)	\
    ( (This)->lpVtbl -> GetContent(This,content) ) 

#define IWinMLChatCompletionResult_GetReasoningContent(This,reasoningContent)	\
    ( (This)->lpVtbl -> GetReasoningContent(This,reasoningContent) ) 

#define IWinMLChatCompletionResult_GetToolCallCount(This,toolCallCount)	\
    ( (This)->lpVtbl -> GetToolCallCount(This,toolCallCount) ) 

#define IWinMLChatCompletionResult_GetToolCall(This,toolCallIndex,callId,toolName,argumentsJson)	\
    ( (This)->lpVtbl -> GetToolCall(This,toolCallIndex,callId,toolName,argumentsJson) ) 

#define IWinMLChatCompletionResult_GetTokenCounts(This,promptTokenCount,completionTokenCount)	\
    ( (This)->lpVtbl -> GetTokenCounts(This,promptTokenCount,completionTokenCount) ) 

#define IWinMLChatCompletionResult_GetFinishReason(This,reason)	\
    ( (This)->lpVtbl -> GetFinishReason(This,reason) ) 

#define IWinMLChatCompletionResult_GetErrorCode(This,errorCode)	\
    ( (This)->lpVtbl -> GetErrorCode(This,errorCode) ) 

#define IWinMLChatCompletionResult_GetTextGenerationResult(This,result)	\
    ( (This)->lpVtbl -> GetTextGenerationResult(This,result) ) 

#define IWinMLChatCompletionResult_GetPromptCacheUse(This,cacheUse)	\
    ( (This)->lpVtbl -> GetPromptCacheUse(This,cacheUse) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLChatCompletionResult_INTERFACE_DEFINED__ */


#ifndef __IWinMLChatCompletionEventProvenance_INTERFACE_DEFINED__
#define __IWinMLChatCompletionEventProvenance_INTERFACE_DEFINED__

/* interface IWinMLChatCompletionEventProvenance */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLChatCompletionEventProvenance;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d51fb276-e76a-4ae7-bffd-eb1281fa2627")
    IWinMLChatCompletionEventProvenance : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetSourceTokenRange( 
            /* [out] */ UINT32 *firstTokenIndex,
            /* [out] */ UINT32 *tokenCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSourceTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLChatCompletionEventProvenanceVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLChatCompletionEventProvenance * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLChatCompletionEventProvenance * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLChatCompletionEventProvenance * This);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionEventProvenance, GetSourceTokenRange)
        HRESULT ( STDMETHODCALLTYPE *GetSourceTokenRange )( 
            IWinMLChatCompletionEventProvenance * This,
            /* [out] */ UINT32 *firstTokenIndex,
            /* [out] */ UINT32 *tokenCount);
        
        DECLSPEC_XFGVIRT(IWinMLChatCompletionEventProvenance, GetSourceTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetSourceTokenIds )( 
            IWinMLChatCompletionEventProvenance * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        END_INTERFACE
    } IWinMLChatCompletionEventProvenanceVtbl;

    interface IWinMLChatCompletionEventProvenance
    {
        CONST_VTBL struct IWinMLChatCompletionEventProvenanceVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLChatCompletionEventProvenance_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLChatCompletionEventProvenance_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLChatCompletionEventProvenance_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLChatCompletionEventProvenance_GetSourceTokenRange(This,firstTokenIndex,tokenCount)	\
    ( (This)->lpVtbl -> GetSourceTokenRange(This,firstTokenIndex,tokenCount) ) 

#define IWinMLChatCompletionEventProvenance_GetSourceTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetSourceTokenIds(This,tokenCount,tokenIds) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLChatCompletionEventProvenance_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


