

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for C:\__w\1\s\src\runtime\WinMLTasks\idl\WinMLAutomaticSpeechRecognitionTask.idl:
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

#ifndef __WinMLAutomaticSpeechRecognitionTask_h__
#define __WinMLAutomaticSpeechRecognitionTask_h__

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

#ifndef __IWinMLAutomaticSpeechRecognitionTaskFactory_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionTaskFactory_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionTaskFactory IWinMLAutomaticSpeechRecognitionTaskFactory;

#endif 	/* __IWinMLAutomaticSpeechRecognitionTaskFactory_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionConfiguration IWinMLAutomaticSpeechRecognitionConfiguration;

#endif 	/* __IWinMLAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__
#define __IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__
typedef interface IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration;

#endif 	/* __IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLModelAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__
#define __IWinMLModelAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__
typedef interface IWinMLModelAutomaticSpeechRecognitionConfiguration IWinMLModelAutomaticSpeechRecognitionConfiguration;

#endif 	/* __IWinMLModelAutomaticSpeechRecognitionConfiguration_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionTask_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionTask_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionTask IWinMLAutomaticSpeechRecognitionTask;

#endif 	/* __IWinMLAutomaticSpeechRecognitionTask_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionSession_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionSession_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionSession IWinMLAutomaticSpeechRecognitionSession;

#endif 	/* __IWinMLAutomaticSpeechRecognitionSession_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionEncoderInput_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionEncoderInput_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionEncoderInput IWinMLAutomaticSpeechRecognitionEncoderInput;

#endif 	/* __IWinMLAutomaticSpeechRecognitionEncoderInput_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionLiveSession_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionLiveSession_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionLiveSession IWinMLAutomaticSpeechRecognitionLiveSession;

#endif 	/* __IWinMLAutomaticSpeechRecognitionLiveSession_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionLiveInput_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionLiveInput_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionLiveInput IWinMLAutomaticSpeechRecognitionLiveInput;

#endif 	/* __IWinMLAutomaticSpeechRecognitionLiveInput_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionPullStream_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionPullStream_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionPullStream IWinMLAutomaticSpeechRecognitionPullStream;

#endif 	/* __IWinMLAutomaticSpeechRecognitionPullStream_FWD_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionResult_FWD_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionResult_FWD_DEFINED__
typedef interface IWinMLAutomaticSpeechRecognitionResult IWinMLAutomaticSpeechRecognitionResult;

#endif 	/* __IWinMLAutomaticSpeechRecognitionResult_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLRuntime.h"
#include "WinMLTokenizer.h"
#include "WinMLTasksRuntime.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLAutomaticSpeechRecognitionTask_0000_0000 */
/* [local] */ 

#include <WinMLRuntime.h>
#include <WinMLTokenizer.h>
#include <WinMLTasksRuntime.h>















typedef 
enum WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE
    {
        WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE_EMPTY	= 0,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE_READY	= 1,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE_ACTIVE	= 2,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE_RESET_REQUIRED	= 3,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE_CLOSED	= 4
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE;

typedef 
enum WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON
    {
        WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON_INPUT_COMPLETE	= 0,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON_CAPACITY	= 1,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON_CANCELED	= 2,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON_ERROR	= 3
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON;

typedef 
enum WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS
    {
        WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS_UPDATE	= 0,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS_NEED_INPUT	= 1,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS_COMPLETED	= 2,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS_PREDICTION	= 3
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS;

typedef struct WINML_ENCODER_DECODER_AUTOMATIC_SPEECH_RECOGNITION_BINDINGS
    {
    IWinMLPipeline *encoderPipeline;
    IWinMLStage *encoderStage;
    IWinMLPipeline *decoderPipeline;
    IWinMLStage *decoderStage;
    IWinMLExecutionTarget *tensorTarget;
    IWinMLPipeline *preprocessingPipeline;
    IWinMLStage *preprocessingStage;
    BOOL forceEncoderOutputCopy;
    } 	WINML_ENCODER_DECODER_AUTOMATIC_SPEECH_RECOGNITION_BINDINGS;

typedef struct WINML_AUTOMATIC_SPEECH_RECOGNITION_WAVEFORM_METADATA
    {
    UINT32 sampleRate;
    UINT32 channelCount;
    UINT64 validSampleCount;
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_WAVEFORM_METADATA;

typedef 
enum WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE
    {
        WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE_TRANSCRIBE	= 0,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE_TRANSLATE	= 1
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE;

typedef 
enum WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS
    {
        WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS_NONE	= 0,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS_COMPILED_PROGRAM_DIRECTORY	= 0x1,
        WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS_COMPILED_PROGRAM_STORAGE	= 0x2
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS);
typedef struct WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTIONS
    {
    WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTION_FIELDS presentFields;
    /* [unique][string] */ LPCWSTR compiledProgramDirectory;
    WINML_COMPILED_PROGRAM_STORAGE compiledProgramStorage;
    } 	WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTIONS;



extern RPC_IF_HANDLE __MIDL_itf_WinMLAutomaticSpeechRecognitionTask_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLAutomaticSpeechRecognitionTask_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLAutomaticSpeechRecognitionTaskFactory_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionTaskFactory_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionTaskFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionTaskFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("249c4554-2f03-4625-9147-601b271bee71")
    IWinMLAutomaticSpeechRecognitionTaskFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateAutomaticSpeechRecognitionTask( 
            /* [in] */ IWinMLTokenizer *tokenizer,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionTask **task) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionTaskFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionTaskFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionTaskFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionTaskFactory, CreateAutomaticSpeechRecognitionTask)
        HRESULT ( STDMETHODCALLTYPE *CreateAutomaticSpeechRecognitionTask )( 
            IWinMLAutomaticSpeechRecognitionTaskFactory * This,
            /* [in] */ IWinMLTokenizer *tokenizer,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionTask **task);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionTaskFactoryVtbl;

    interface IWinMLAutomaticSpeechRecognitionTaskFactory
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionTaskFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionTaskFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionTaskFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionTaskFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionTaskFactory_CreateAutomaticSpeechRecognitionTask(This,tokenizer,task)	\
    ( (This)->lpVtbl -> CreateAutomaticSpeechRecognitionTask(This,tokenizer,task) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionTaskFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("672e7f18-75de-4cbd-8194-33122f55b795")
    IWinMLAutomaticSpeechRecognitionConfiguration : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Validate( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetLanguage( 
            /* [unique][string][in] */ LPCWSTR language) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetLanguage( 
            /* [retval][string][out] */ LPWSTR *language) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetMode( 
            /* [in] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE mode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetMode( 
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE *mode) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetPredictionsEnabled( 
            /* [in] */ BOOL enabled) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPredictionsEnabled( 
            /* [retval][out] */ BOOL *enabled) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, Validate)
        HRESULT ( STDMETHODCALLTYPE *Validate )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetLanguage)
        HRESULT ( STDMETHODCALLTYPE *SetLanguage )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [unique][string][in] */ LPCWSTR language);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetLanguage)
        HRESULT ( STDMETHODCALLTYPE *GetLanguage )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][string][out] */ LPWSTR *language);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetMode)
        HRESULT ( STDMETHODCALLTYPE *SetMode )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetMode)
        HRESULT ( STDMETHODCALLTYPE *GetMode )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetPredictionsEnabled)
        HRESULT ( STDMETHODCALLTYPE *SetPredictionsEnabled )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ BOOL enabled);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetPredictionsEnabled)
        HRESULT ( STDMETHODCALLTYPE *GetPredictionsEnabled )( 
            IWinMLAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][out] */ BOOL *enabled);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionConfigurationVtbl;

    interface IWinMLAutomaticSpeechRecognitionConfiguration
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionConfiguration_Validate(This)	\
    ( (This)->lpVtbl -> Validate(This) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_SetLanguage(This,language)	\
    ( (This)->lpVtbl -> SetLanguage(This,language) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_GetLanguage(This,language)	\
    ( (This)->lpVtbl -> GetLanguage(This,language) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_SetMode(This,mode)	\
    ( (This)->lpVtbl -> SetMode(This,mode) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_GetMode(This,mode)	\
    ( (This)->lpVtbl -> GetMode(This,mode) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_SetPredictionsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> SetPredictionsEnabled(This,enabled) ) 

#define IWinMLAutomaticSpeechRecognitionConfiguration_GetPredictionsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> GetPredictionsEnabled(This,enabled) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__ */


#ifndef __IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__
#define __IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__

/* interface IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("ca2d4314-63e0-4b6a-a9aa-f928addb4d38")
    IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration : public IWinMLAutomaticSpeechRecognitionConfiguration
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetBindings( 
            /* [in] */ const WINML_ENCODER_DECODER_AUTOMATIC_SPEECH_RECOGNITION_BINDINGS *bindings) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetBindings( 
            /* [out] */ WINML_ENCODER_DECODER_AUTOMATIC_SPEECH_RECOGNITION_BINDINGS *bindings) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLEncoderDecoderAutomaticSpeechRecognitionConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, Validate)
        HRESULT ( STDMETHODCALLTYPE *Validate )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetLanguage)
        HRESULT ( STDMETHODCALLTYPE *SetLanguage )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [unique][string][in] */ LPCWSTR language);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetLanguage)
        HRESULT ( STDMETHODCALLTYPE *GetLanguage )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][string][out] */ LPWSTR *language);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetMode)
        HRESULT ( STDMETHODCALLTYPE *SetMode )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetMode)
        HRESULT ( STDMETHODCALLTYPE *GetMode )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetPredictionsEnabled)
        HRESULT ( STDMETHODCALLTYPE *SetPredictionsEnabled )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ BOOL enabled);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetPredictionsEnabled)
        HRESULT ( STDMETHODCALLTYPE *GetPredictionsEnabled )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][out] */ BOOL *enabled);
        
        DECLSPEC_XFGVIRT(IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration, SetBindings)
        HRESULT ( STDMETHODCALLTYPE *SetBindings )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ const WINML_ENCODER_DECODER_AUTOMATIC_SPEECH_RECOGNITION_BINDINGS *bindings);
        
        DECLSPEC_XFGVIRT(IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration, GetBindings)
        HRESULT ( STDMETHODCALLTYPE *GetBindings )( 
            IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration * This,
            /* [out] */ WINML_ENCODER_DECODER_AUTOMATIC_SPEECH_RECOGNITION_BINDINGS *bindings);
        
        END_INTERFACE
    } IWinMLEncoderDecoderAutomaticSpeechRecognitionConfigurationVtbl;

    interface IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration
    {
        CONST_VTBL struct IWinMLEncoderDecoderAutomaticSpeechRecognitionConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_Validate(This)	\
    ( (This)->lpVtbl -> Validate(This) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_SetLanguage(This,language)	\
    ( (This)->lpVtbl -> SetLanguage(This,language) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_GetLanguage(This,language)	\
    ( (This)->lpVtbl -> GetLanguage(This,language) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_SetMode(This,mode)	\
    ( (This)->lpVtbl -> SetMode(This,mode) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_GetMode(This,mode)	\
    ( (This)->lpVtbl -> GetMode(This,mode) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_SetPredictionsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> SetPredictionsEnabled(This,enabled) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_GetPredictionsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> GetPredictionsEnabled(This,enabled) ) 


#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_SetBindings(This,bindings)	\
    ( (This)->lpVtbl -> SetBindings(This,bindings) ) 

#define IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_GetBindings(This,bindings)	\
    ( (This)->lpVtbl -> GetBindings(This,bindings) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLEncoderDecoderAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__ */


#ifndef __IWinMLModelAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__
#define __IWinMLModelAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__

/* interface IWinMLModelAutomaticSpeechRecognitionConfiguration */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLModelAutomaticSpeechRecognitionConfiguration;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("3b6932a2-a570-4b23-9781-78b6ae4c7071")
    IWinMLModelAutomaticSpeechRecognitionConfiguration : public IWinMLAutomaticSpeechRecognitionConfiguration
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetModel( 
            /* [in] */ IWinMLExecutionTarget *target,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ const WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTIONS *options) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLModelAutomaticSpeechRecognitionConfigurationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, Validate)
        HRESULT ( STDMETHODCALLTYPE *Validate )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetLanguage)
        HRESULT ( STDMETHODCALLTYPE *SetLanguage )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [unique][string][in] */ LPCWSTR language);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetLanguage)
        HRESULT ( STDMETHODCALLTYPE *GetLanguage )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][string][out] */ LPWSTR *language);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetMode)
        HRESULT ( STDMETHODCALLTYPE *SetMode )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE mode);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetMode)
        HRESULT ( STDMETHODCALLTYPE *GetMode )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_MODE *mode);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, SetPredictionsEnabled)
        HRESULT ( STDMETHODCALLTYPE *SetPredictionsEnabled )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ BOOL enabled);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionConfiguration, GetPredictionsEnabled)
        HRESULT ( STDMETHODCALLTYPE *GetPredictionsEnabled )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [retval][out] */ BOOL *enabled);
        
        DECLSPEC_XFGVIRT(IWinMLModelAutomaticSpeechRecognitionConfiguration, SetModel)
        HRESULT ( STDMETHODCALLTYPE *SetModel )( 
            IWinMLModelAutomaticSpeechRecognitionConfiguration * This,
            /* [in] */ IWinMLExecutionTarget *target,
            /* [in] */ IWinMLModel *model,
            /* [unique][in] */ const WINML_AUTOMATIC_SPEECH_RECOGNITION_MODEL_OPTIONS *options);
        
        END_INTERFACE
    } IWinMLModelAutomaticSpeechRecognitionConfigurationVtbl;

    interface IWinMLModelAutomaticSpeechRecognitionConfiguration
    {
        CONST_VTBL struct IWinMLModelAutomaticSpeechRecognitionConfigurationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLModelAutomaticSpeechRecognitionConfiguration_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLModelAutomaticSpeechRecognitionConfiguration_Validate(This)	\
    ( (This)->lpVtbl -> Validate(This) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_SetLanguage(This,language)	\
    ( (This)->lpVtbl -> SetLanguage(This,language) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_GetLanguage(This,language)	\
    ( (This)->lpVtbl -> GetLanguage(This,language) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_SetMode(This,mode)	\
    ( (This)->lpVtbl -> SetMode(This,mode) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_GetMode(This,mode)	\
    ( (This)->lpVtbl -> GetMode(This,mode) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_SetPredictionsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> SetPredictionsEnabled(This,enabled) ) 

#define IWinMLModelAutomaticSpeechRecognitionConfiguration_GetPredictionsEnabled(This,enabled)	\
    ( (This)->lpVtbl -> GetPredictionsEnabled(This,enabled) ) 


#define IWinMLModelAutomaticSpeechRecognitionConfiguration_SetModel(This,target,model,options)	\
    ( (This)->lpVtbl -> SetModel(This,target,model,options) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLModelAutomaticSpeechRecognitionConfiguration_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionTask_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionTask_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionTask */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionTask;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("7bab82df-7026-45e0-898d-53c40e3962a8")
    IWinMLAutomaticSpeechRecognitionTask : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateConfiguration( 
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionConfiguration **configuration) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateSession( 
            /* [in] */ IWinMLAutomaticSpeechRecognitionConfiguration *configuration,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionSession **session) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionTaskVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionTask * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionTask * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionTask * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionTask, CreateConfiguration)
        HRESULT ( STDMETHODCALLTYPE *CreateConfiguration )( 
            IWinMLAutomaticSpeechRecognitionTask * This,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionConfiguration **configuration);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionTask, CreateSession)
        HRESULT ( STDMETHODCALLTYPE *CreateSession )( 
            IWinMLAutomaticSpeechRecognitionTask * This,
            /* [in] */ IWinMLAutomaticSpeechRecognitionConfiguration *configuration,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionSession **session);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionTaskVtbl;

    interface IWinMLAutomaticSpeechRecognitionTask
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionTaskVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionTask_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionTask_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionTask_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionTask_CreateConfiguration(This,configuration)	\
    ( (This)->lpVtbl -> CreateConfiguration(This,configuration) ) 

#define IWinMLAutomaticSpeechRecognitionTask_CreateSession(This,configuration,session)	\
    ( (This)->lpVtbl -> CreateSession(This,configuration,session) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionTask_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionSession_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionSession_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionSession */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionSession;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("b0ce1ef5-1778-4448-87b4-b800ea45dbcd")
    IWinMLAutomaticSpeechRecognitionSession : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetState( 
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE *state) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetRuntime( 
            /* [retval][out] */ IWinMLRuntime **runtime) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetConfiguration( 
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionConfiguration **configuration) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE TranscribeWaveform( 
            /* [in] */ IWinMLTensor *waveform,
            /* [in] */ const WINML_AUTOMATIC_SPEECH_RECOGNITION_WAVEFORM_METADATA *metadata,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionPullStream **stream) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Reset( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionSessionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionSession * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionSession * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionSession, GetState)
        HRESULT ( STDMETHODCALLTYPE *GetState )( 
            IWinMLAutomaticSpeechRecognitionSession * This,
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_SESSION_STATE *state);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionSession, GetRuntime)
        HRESULT ( STDMETHODCALLTYPE *GetRuntime )( 
            IWinMLAutomaticSpeechRecognitionSession * This,
            /* [retval][out] */ IWinMLRuntime **runtime);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionSession, GetConfiguration)
        HRESULT ( STDMETHODCALLTYPE *GetConfiguration )( 
            IWinMLAutomaticSpeechRecognitionSession * This,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionConfiguration **configuration);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionSession, TranscribeWaveform)
        HRESULT ( STDMETHODCALLTYPE *TranscribeWaveform )( 
            IWinMLAutomaticSpeechRecognitionSession * This,
            /* [in] */ IWinMLTensor *waveform,
            /* [in] */ const WINML_AUTOMATIC_SPEECH_RECOGNITION_WAVEFORM_METADATA *metadata,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionPullStream **stream);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionSession, Reset)
        HRESULT ( STDMETHODCALLTYPE *Reset )( 
            IWinMLAutomaticSpeechRecognitionSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionSession, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLAutomaticSpeechRecognitionSession * This);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionSessionVtbl;

    interface IWinMLAutomaticSpeechRecognitionSession
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionSessionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionSession_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionSession_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionSession_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionSession_GetState(This,state)	\
    ( (This)->lpVtbl -> GetState(This,state) ) 

#define IWinMLAutomaticSpeechRecognitionSession_GetRuntime(This,runtime)	\
    ( (This)->lpVtbl -> GetRuntime(This,runtime) ) 

#define IWinMLAutomaticSpeechRecognitionSession_GetConfiguration(This,configuration)	\
    ( (This)->lpVtbl -> GetConfiguration(This,configuration) ) 

#define IWinMLAutomaticSpeechRecognitionSession_TranscribeWaveform(This,waveform,metadata,cancellation,stream)	\
    ( (This)->lpVtbl -> TranscribeWaveform(This,waveform,metadata,cancellation,stream) ) 

#define IWinMLAutomaticSpeechRecognitionSession_Reset(This)	\
    ( (This)->lpVtbl -> Reset(This) ) 

#define IWinMLAutomaticSpeechRecognitionSession_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionSession_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionEncoderInput_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionEncoderInput_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionEncoderInput */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionEncoderInput;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("db6df926-1c60-45da-91ea-a92c81d13095")
    IWinMLAutomaticSpeechRecognitionEncoderInput : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE TranscribeEncoderInput( 
            /* [in] */ IWinMLTensor *encoderInput,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionPullStream **stream) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionEncoderInputVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionEncoderInput * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionEncoderInput * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionEncoderInput * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionEncoderInput, TranscribeEncoderInput)
        HRESULT ( STDMETHODCALLTYPE *TranscribeEncoderInput )( 
            IWinMLAutomaticSpeechRecognitionEncoderInput * This,
            /* [in] */ IWinMLTensor *encoderInput,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionPullStream **stream);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionEncoderInputVtbl;

    interface IWinMLAutomaticSpeechRecognitionEncoderInput
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionEncoderInputVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionEncoderInput_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionEncoderInput_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionEncoderInput_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionEncoderInput_TranscribeEncoderInput(This,encoderInput,cancellation,stream)	\
    ( (This)->lpVtbl -> TranscribeEncoderInput(This,encoderInput,cancellation,stream) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionEncoderInput_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionLiveSession_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionLiveSession_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionLiveSession */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionLiveSession;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("3cc89611-57fb-46bf-8d48-e4092763a7cc")
    IWinMLAutomaticSpeechRecognitionLiveSession : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE BeginLiveInput( 
            /* [in] */ const WINML_AUTOMATIC_SPEECH_RECOGNITION_WAVEFORM_METADATA *metadata,
            /* [in] */ UINT32 maximumPendingChunks,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [out] */ IWinMLAutomaticSpeechRecognitionPullStream **stream,
            /* [out] */ IWinMLAutomaticSpeechRecognitionLiveInput **input) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionLiveSessionVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionLiveSession * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionLiveSession * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionLiveSession * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionLiveSession, BeginLiveInput)
        HRESULT ( STDMETHODCALLTYPE *BeginLiveInput )( 
            IWinMLAutomaticSpeechRecognitionLiveSession * This,
            /* [in] */ const WINML_AUTOMATIC_SPEECH_RECOGNITION_WAVEFORM_METADATA *metadata,
            /* [in] */ UINT32 maximumPendingChunks,
            /* [in][unique] */ IWinMLCancellationSource *cancellation,
            /* [out] */ IWinMLAutomaticSpeechRecognitionPullStream **stream,
            /* [out] */ IWinMLAutomaticSpeechRecognitionLiveInput **input);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionLiveSessionVtbl;

    interface IWinMLAutomaticSpeechRecognitionLiveSession
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionLiveSessionVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionLiveSession_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionLiveSession_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionLiveSession_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionLiveSession_BeginLiveInput(This,metadata,maximumPendingChunks,cancellation,stream,input)	\
    ( (This)->lpVtbl -> BeginLiveInput(This,metadata,maximumPendingChunks,cancellation,stream,input) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionLiveSession_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionLiveInput_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionLiveInput_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionLiveInput */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionLiveInput;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("eef894c7-7861-43bf-92e4-5899e5439f9a")
    IWinMLAutomaticSpeechRecognitionLiveInput : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE WriteChunk( 
            /* [in] */ UINT64 chunkId,
            /* [in] */ IWinMLTensor *waveform,
            /* [in] */ UINT64 validSampleCount,
            /* [out] */ BOOL *accepted,
            /* [out] */ BOOL *hasLifetimeWatermark,
            /* [out] */ UINT64 *lifetimeWatermark) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CompleteInput( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetLifetimeWatermark( 
            /* [out] */ BOOL *hasLifetimeWatermark,
            /* [out] */ UINT64 *lifetimeWatermark) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionLiveInputVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionLiveInput, WriteChunk)
        HRESULT ( STDMETHODCALLTYPE *WriteChunk )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This,
            /* [in] */ UINT64 chunkId,
            /* [in] */ IWinMLTensor *waveform,
            /* [in] */ UINT64 validSampleCount,
            /* [out] */ BOOL *accepted,
            /* [out] */ BOOL *hasLifetimeWatermark,
            /* [out] */ UINT64 *lifetimeWatermark);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionLiveInput, CompleteInput)
        HRESULT ( STDMETHODCALLTYPE *CompleteInput )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionLiveInput, GetLifetimeWatermark)
        HRESULT ( STDMETHODCALLTYPE *GetLifetimeWatermark )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This,
            /* [out] */ BOOL *hasLifetimeWatermark,
            /* [out] */ UINT64 *lifetimeWatermark);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionLiveInput, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLAutomaticSpeechRecognitionLiveInput * This);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionLiveInputVtbl;

    interface IWinMLAutomaticSpeechRecognitionLiveInput
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionLiveInputVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionLiveInput_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionLiveInput_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionLiveInput_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionLiveInput_WriteChunk(This,chunkId,waveform,validSampleCount,accepted,hasLifetimeWatermark,lifetimeWatermark)	\
    ( (This)->lpVtbl -> WriteChunk(This,chunkId,waveform,validSampleCount,accepted,hasLifetimeWatermark,lifetimeWatermark) ) 

#define IWinMLAutomaticSpeechRecognitionLiveInput_CompleteInput(This)	\
    ( (This)->lpVtbl -> CompleteInput(This) ) 

#define IWinMLAutomaticSpeechRecognitionLiveInput_GetLifetimeWatermark(This,hasLifetimeWatermark,lifetimeWatermark)	\
    ( (This)->lpVtbl -> GetLifetimeWatermark(This,hasLifetimeWatermark,lifetimeWatermark) ) 

#define IWinMLAutomaticSpeechRecognitionLiveInput_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionLiveInput_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionPullStream_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionPullStream_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionPullStream */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionPullStream;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("9ed7fe5e-0730-4890-a956-7b9c2f5c697b")
    IWinMLAutomaticSpeechRecognitionPullStream : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE ReadNext( 
            /* [out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS *readStatus,
            /* [string][out] */ LPCWSTR *fragment) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetResult( 
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionResult **result) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Close( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionPullStreamVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionPullStream * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionPullStream * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionPullStream * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionPullStream, ReadNext)
        HRESULT ( STDMETHODCALLTYPE *ReadNext )( 
            IWinMLAutomaticSpeechRecognitionPullStream * This,
            /* [out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_READ_STATUS *readStatus,
            /* [string][out] */ LPCWSTR *fragment);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionPullStream, GetResult)
        HRESULT ( STDMETHODCALLTYPE *GetResult )( 
            IWinMLAutomaticSpeechRecognitionPullStream * This,
            /* [retval][out] */ IWinMLAutomaticSpeechRecognitionResult **result);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionPullStream, Close)
        HRESULT ( STDMETHODCALLTYPE *Close )( 
            IWinMLAutomaticSpeechRecognitionPullStream * This);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionPullStreamVtbl;

    interface IWinMLAutomaticSpeechRecognitionPullStream
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionPullStreamVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionPullStream_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionPullStream_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionPullStream_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionPullStream_ReadNext(This,readStatus,fragment)	\
    ( (This)->lpVtbl -> ReadNext(This,readStatus,fragment) ) 

#define IWinMLAutomaticSpeechRecognitionPullStream_GetResult(This,result)	\
    ( (This)->lpVtbl -> GetResult(This,result) ) 

#define IWinMLAutomaticSpeechRecognitionPullStream_Close(This)	\
    ( (This)->lpVtbl -> Close(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionPullStream_INTERFACE_DEFINED__ */


#ifndef __IWinMLAutomaticSpeechRecognitionResult_INTERFACE_DEFINED__
#define __IWinMLAutomaticSpeechRecognitionResult_INTERFACE_DEFINED__

/* interface IWinMLAutomaticSpeechRecognitionResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAutomaticSpeechRecognitionResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("4f8b347d-8c8d-4d18-a50c-8b4615773208")
    IWinMLAutomaticSpeechRecognitionResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetTranscript( 
            /* [string][out] */ LPCWSTR *transcript) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetFinishReason( 
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON *reason) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetErrorCode( 
            /* [retval][out] */ HRESULT *errorCode) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAutomaticSpeechRecognitionResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAutomaticSpeechRecognitionResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAutomaticSpeechRecognitionResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAutomaticSpeechRecognitionResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionResult, GetTranscript)
        HRESULT ( STDMETHODCALLTYPE *GetTranscript )( 
            IWinMLAutomaticSpeechRecognitionResult * This,
            /* [string][out] */ LPCWSTR *transcript);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionResult, GetFinishReason)
        HRESULT ( STDMETHODCALLTYPE *GetFinishReason )( 
            IWinMLAutomaticSpeechRecognitionResult * This,
            /* [retval][out] */ WINML_AUTOMATIC_SPEECH_RECOGNITION_FINISH_REASON *reason);
        
        DECLSPEC_XFGVIRT(IWinMLAutomaticSpeechRecognitionResult, GetErrorCode)
        HRESULT ( STDMETHODCALLTYPE *GetErrorCode )( 
            IWinMLAutomaticSpeechRecognitionResult * This,
            /* [retval][out] */ HRESULT *errorCode);
        
        END_INTERFACE
    } IWinMLAutomaticSpeechRecognitionResultVtbl;

    interface IWinMLAutomaticSpeechRecognitionResult
    {
        CONST_VTBL struct IWinMLAutomaticSpeechRecognitionResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAutomaticSpeechRecognitionResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAutomaticSpeechRecognitionResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAutomaticSpeechRecognitionResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAutomaticSpeechRecognitionResult_GetTranscript(This,transcript)	\
    ( (This)->lpVtbl -> GetTranscript(This,transcript) ) 

#define IWinMLAutomaticSpeechRecognitionResult_GetFinishReason(This,reason)	\
    ( (This)->lpVtbl -> GetFinishReason(This,reason) ) 

#define IWinMLAutomaticSpeechRecognitionResult_GetErrorCode(This,errorCode)	\
    ( (This)->lpVtbl -> GetErrorCode(This,errorCode) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAutomaticSpeechRecognitionResult_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


