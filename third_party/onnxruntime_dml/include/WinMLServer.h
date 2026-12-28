

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLServer.idl:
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

#ifndef __WinMLServer_h__
#define __WinMLServer_h__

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

#ifndef __IWinMLServer_FWD_DEFINED__
#define __IWinMLServer_FWD_DEFINED__
typedef interface IWinMLServer IWinMLServer;

#endif 	/* __IWinMLServer_FWD_DEFINED__ */


#ifndef __IWinMLServerModelContext_FWD_DEFINED__
#define __IWinMLServerModelContext_FWD_DEFINED__
typedef interface IWinMLServerModelContext IWinMLServerModelContext;

#endif 	/* __IWinMLServerModelContext_FWD_DEFINED__ */


#ifndef __IWinMLServerModelFormatting_FWD_DEFINED__
#define __IWinMLServerModelFormatting_FWD_DEFINED__
typedef interface IWinMLServerModelFormatting IWinMLServerModelFormatting;

#endif 	/* __IWinMLServerModelFormatting_FWD_DEFINED__ */


#ifndef __IWinMLServerAccessKey_FWD_DEFINED__
#define __IWinMLServerAccessKey_FWD_DEFINED__
typedef interface IWinMLServerAccessKey IWinMLServerAccessKey;

#endif 	/* __IWinMLServerAccessKey_FWD_DEFINED__ */


#ifndef __IWinMLServerFactory_FWD_DEFINED__
#define __IWinMLServerFactory_FWD_DEFINED__
typedef interface IWinMLServerFactory IWinMLServerFactory;

#endif 	/* __IWinMLServerFactory_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLConversation.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLServer_0000_0000 */
/* [local] */ 

#include <WinMLTasks.h>







typedef 
enum WINML_SERVER_STATE
    {
        WINML_SERVER_STATE_CREATED	= 0,
        WINML_SERVER_STATE_RUNNING	= 1,
        WINML_SERVER_STATE_STOPPING	= 2,
        WINML_SERVER_STATE_STOPPED	= 3
    } 	WINML_SERVER_STATE;

typedef 
enum WINML_SERVER_MODEL_CAPABILITY_FLAGS
    {
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_NONE	= 0,
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_TOOL_CALLS	= 0x1,
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_PARALLEL_TOOL_CALLS	= 0x2,
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_JSON_SCHEMA	= 0x4,
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_REASONING	= 0x8,
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_CONSTRAINED_LOGITS	= 0x10,
        WINML_SERVER_MODEL_CAPABILITY_FLAGS_VISION	= 0x20
    } 	WINML_SERVER_MODEL_CAPABILITY_FLAGS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_SERVER_MODEL_CAPABILITY_FLAGS);
typedef 
enum WINML_SERVER_REASONING_EFFORT_FLAGS
    {
        WINML_SERVER_REASONING_EFFORT_FLAGS_NONE	= 0,
        WINML_SERVER_REASONING_EFFORT_FLAGS_DISABLED	= 0x1,
        WINML_SERVER_REASONING_EFFORT_FLAGS_MINIMAL	= 0x2,
        WINML_SERVER_REASONING_EFFORT_FLAGS_LOW	= 0x4,
        WINML_SERVER_REASONING_EFFORT_FLAGS_MEDIUM	= 0x8,
        WINML_SERVER_REASONING_EFFORT_FLAGS_HIGH	= 0x10,
        WINML_SERVER_REASONING_EFFORT_FLAGS_XHIGH	= 0x20,
        WINML_SERVER_REASONING_EFFORT_FLAGS_MAX	= 0x40
    } 	WINML_SERVER_REASONING_EFFORT_FLAGS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_SERVER_REASONING_EFFORT_FLAGS);
typedef struct WINML_SERVER_OPTIONS
    {
    UINT16 port;
    UINT32 maximumModels;
    UINT32 maximumActiveRequests;
    UINT32 maximumQueuedRequestsPerModel;
    UINT32 queueWaitTimeoutMilliseconds;
    UINT32 readTimeoutMilliseconds;
    UINT32 writeTimeoutMilliseconds;
    UINT32 keepAliveMaximumRequests;
    UINT64 maximumRequestBodyBytes;
    UINT32 maximumMessages;
    UINT32 maximumTools;
    UINT32 maximumToolCallsPerMessage;
    UINT32 maximumSchemaBytes;
    UINT32 maximumCompletionTokens;
    UINT64 maximumResponseBytes;
    UINT32 maximumSseEventBytes;
    BOOL enableDiagnostics;
    UINT32 maximumImagesPerRequest;
    UINT32 maximumImageBytes;
    UINT32 maximumImagePixels;
    } 	WINML_SERVER_OPTIONS;

typedef struct WINML_SERVER_MODEL_CAPABILITIES
    {
    UINT64 contextWindowTokens;
    UINT32 maximumOutputTokens;
    WINML_SERVER_MODEL_CAPABILITY_FLAGS capabilityFlags;
    WINML_SERVER_REASONING_EFFORT_FLAGS reasoningEffortMask;
    } 	WINML_SERVER_MODEL_CAPABILITIES;

typedef 
enum WINML_SERVER_CONTEXT_DISCLOSURE
    {
        WINML_SERVER_CONTEXT_DISCLOSURE_UNKNOWN	= 0,
        WINML_SERVER_CONTEXT_DISCLOSURE_ARTIFACT_DECLARED	= 1
    } 	WINML_SERVER_CONTEXT_DISCLOSURE;

typedef struct WINML_SERVER_MODEL_CONTEXT
    {
    WINML_SERVER_CONTEXT_DISCLOSURE declaredContextDisclosure;
    UINT64 declaredContextWindowTokens;
    } 	WINML_SERVER_MODEL_CONTEXT;

typedef 
enum WINML_SERVER_GENERATION_ENFORCEMENT_POLICY
    {
        WINML_SERVER_GENERATION_ENFORCEMENT_POLICY_CONVERSATION_CONSTRAINTS	= 0,
        WINML_SERVER_GENERATION_ENFORCEMENT_POLICY_NATURAL	= 1
    } 	WINML_SERVER_GENERATION_ENFORCEMENT_POLICY;

typedef struct WINML_SERVER_LANE
    {
    IWinMLTasks *taskRuntime;
    IWinMLTokenizer *tokenizer;
    IWinMLTextGenerationConfiguration *configuration;
    /* [unique] */ IWinMLMediaEncoder *mediaEncoder;
    WINML_SERVER_GENERATION_ENFORCEMENT_POLICY generationEnforcementPolicy;
    } 	WINML_SERVER_LANE;

typedef struct WINML_SERVER_MODEL_REGISTRATION
    {
    /* [string] */ LPCWSTR modelId;
    /* [string] */ LPCWSTR ownedBy;
    WINML_SERVER_MODEL_CAPABILITIES capabilities;
    UINT32 laneCount;
    /* [size_is] */ const WINML_SERVER_LANE *lanes;
    } 	WINML_SERVER_MODEL_REGISTRATION;



extern RPC_IF_HANDLE __MIDL_itf_WinMLServer_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLServer_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLServer_INTERFACE_DEFINED__
#define __IWinMLServer_INTERFACE_DEFINED__

/* interface IWinMLServer */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLServer;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("868a81c0-6c75-4ad6-a3b2-433a45a62892")
    IWinMLServer : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE RegisterModel( 
            /* [in] */ const WINML_SERVER_MODEL_REGISTRATION *registration) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Start( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetState( 
            /* [retval][out] */ WINML_SERVER_STATE *state) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPort( 
            /* [retval][out] */ UINT16 *port) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Stop( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLServerVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLServer * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLServer * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLServer * This);
        
        DECLSPEC_XFGVIRT(IWinMLServer, RegisterModel)
        HRESULT ( STDMETHODCALLTYPE *RegisterModel )( 
            IWinMLServer * This,
            /* [in] */ const WINML_SERVER_MODEL_REGISTRATION *registration);
        
        DECLSPEC_XFGVIRT(IWinMLServer, Start)
        HRESULT ( STDMETHODCALLTYPE *Start )( 
            IWinMLServer * This);
        
        DECLSPEC_XFGVIRT(IWinMLServer, GetState)
        HRESULT ( STDMETHODCALLTYPE *GetState )( 
            IWinMLServer * This,
            /* [retval][out] */ WINML_SERVER_STATE *state);
        
        DECLSPEC_XFGVIRT(IWinMLServer, GetPort)
        HRESULT ( STDMETHODCALLTYPE *GetPort )( 
            IWinMLServer * This,
            /* [retval][out] */ UINT16 *port);
        
        DECLSPEC_XFGVIRT(IWinMLServer, Stop)
        HRESULT ( STDMETHODCALLTYPE *Stop )( 
            IWinMLServer * This);
        
        END_INTERFACE
    } IWinMLServerVtbl;

    interface IWinMLServer
    {
        CONST_VTBL struct IWinMLServerVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLServer_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLServer_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLServer_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLServer_RegisterModel(This,registration)	\
    ( (This)->lpVtbl -> RegisterModel(This,registration) ) 

#define IWinMLServer_Start(This)	\
    ( (This)->lpVtbl -> Start(This) ) 

#define IWinMLServer_GetState(This,state)	\
    ( (This)->lpVtbl -> GetState(This,state) ) 

#define IWinMLServer_GetPort(This,port)	\
    ( (This)->lpVtbl -> GetPort(This,port) ) 

#define IWinMLServer_Stop(This)	\
    ( (This)->lpVtbl -> Stop(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLServer_INTERFACE_DEFINED__ */


#ifndef __IWinMLServerModelContext_INTERFACE_DEFINED__
#define __IWinMLServerModelContext_INTERFACE_DEFINED__

/* interface IWinMLServerModelContext */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLServerModelContext;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("4a1c8e07-93b6-4f52-8d21-6e5c07b4a938")
    IWinMLServerModelContext : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetModelContext( 
            /* [string][in] */ LPCWSTR modelId,
            /* [in] */ const WINML_SERVER_MODEL_CONTEXT *context) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLServerModelContextVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLServerModelContext * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLServerModelContext * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLServerModelContext * This);
        
        DECLSPEC_XFGVIRT(IWinMLServerModelContext, SetModelContext)
        HRESULT ( STDMETHODCALLTYPE *SetModelContext )( 
            IWinMLServerModelContext * This,
            /* [string][in] */ LPCWSTR modelId,
            /* [in] */ const WINML_SERVER_MODEL_CONTEXT *context);
        
        END_INTERFACE
    } IWinMLServerModelContextVtbl;

    interface IWinMLServerModelContext
    {
        CONST_VTBL struct IWinMLServerModelContextVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLServerModelContext_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLServerModelContext_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLServerModelContext_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLServerModelContext_SetModelContext(This,modelId,context)	\
    ( (This)->lpVtbl -> SetModelContext(This,modelId,context) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLServerModelContext_INTERFACE_DEFINED__ */


#ifndef __IWinMLServerModelFormatting_INTERFACE_DEFINED__
#define __IWinMLServerModelFormatting_INTERFACE_DEFINED__

/* interface IWinMLServerModelFormatting */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLServerModelFormatting;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("cd628963-af51-4579-8001-c82851db6bfc")
    IWinMLServerModelFormatting : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetModelFormatterMode( 
            /* [string][in] */ LPCWSTR modelId,
            /* [in] */ WINML_CONVERSATION_FORMATTER_MODE formatterMode) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLServerModelFormattingVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLServerModelFormatting * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLServerModelFormatting * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLServerModelFormatting * This);
        
        DECLSPEC_XFGVIRT(IWinMLServerModelFormatting, SetModelFormatterMode)
        HRESULT ( STDMETHODCALLTYPE *SetModelFormatterMode )( 
            IWinMLServerModelFormatting * This,
            /* [string][in] */ LPCWSTR modelId,
            /* [in] */ WINML_CONVERSATION_FORMATTER_MODE formatterMode);
        
        END_INTERFACE
    } IWinMLServerModelFormattingVtbl;

    interface IWinMLServerModelFormatting
    {
        CONST_VTBL struct IWinMLServerModelFormattingVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLServerModelFormatting_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLServerModelFormatting_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLServerModelFormatting_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLServerModelFormatting_SetModelFormatterMode(This,modelId,formatterMode)	\
    ( (This)->lpVtbl -> SetModelFormatterMode(This,modelId,formatterMode) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLServerModelFormatting_INTERFACE_DEFINED__ */


#ifndef __IWinMLServerAccessKey_INTERFACE_DEFINED__
#define __IWinMLServerAccessKey_INTERFACE_DEFINED__

/* interface IWinMLServerAccessKey */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLServerAccessKey;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("9d3f6b2a-5c47-4e18-b0a9-2f7c8e61d4b5")
    IWinMLServerAccessKey : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetAccessKey( 
            /* [in] */ UINT32 keyCapacity,
            /* [size_is][out] */ CHAR *key,
            /* [out] */ UINT32 *keyLength) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLServerAccessKeyVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLServerAccessKey * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLServerAccessKey * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLServerAccessKey * This);
        
        DECLSPEC_XFGVIRT(IWinMLServerAccessKey, GetAccessKey)
        HRESULT ( STDMETHODCALLTYPE *GetAccessKey )( 
            IWinMLServerAccessKey * This,
            /* [in] */ UINT32 keyCapacity,
            /* [size_is][out] */ CHAR *key,
            /* [out] */ UINT32 *keyLength);
        
        END_INTERFACE
    } IWinMLServerAccessKeyVtbl;

    interface IWinMLServerAccessKey
    {
        CONST_VTBL struct IWinMLServerAccessKeyVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLServerAccessKey_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLServerAccessKey_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLServerAccessKey_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLServerAccessKey_GetAccessKey(This,keyCapacity,key,keyLength)	\
    ( (This)->lpVtbl -> GetAccessKey(This,keyCapacity,key,keyLength) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLServerAccessKey_INTERFACE_DEFINED__ */


#ifndef __IWinMLServerFactory_INTERFACE_DEFINED__
#define __IWinMLServerFactory_INTERFACE_DEFINED__

/* interface IWinMLServerFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLServerFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("eee7d40f-ff12-41a1-8116-9388942f1a8c")
    IWinMLServerFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateServer( 
            /* [in] */ const WINML_SERVER_OPTIONS *options,
            /* [retval][out] */ IWinMLServer **server) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLServerFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLServerFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLServerFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLServerFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLServerFactory, CreateServer)
        HRESULT ( STDMETHODCALLTYPE *CreateServer )( 
            IWinMLServerFactory * This,
            /* [in] */ const WINML_SERVER_OPTIONS *options,
            /* [retval][out] */ IWinMLServer **server);
        
        END_INTERFACE
    } IWinMLServerFactoryVtbl;

    interface IWinMLServerFactory
    {
        CONST_VTBL struct IWinMLServerFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLServerFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLServerFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLServerFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLServerFactory_CreateServer(This,options,server)	\
    ( (This)->lpVtbl -> CreateServer(This,options,server) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLServerFactory_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


