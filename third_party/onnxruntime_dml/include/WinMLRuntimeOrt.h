

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLRuntimeOrt.idl:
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

#ifndef __WinMLRuntimeOrt_h__
#define __WinMLRuntimeOrt_h__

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

#ifndef __IWinMLOrtModelSchema_FWD_DEFINED__
#define __IWinMLOrtModelSchema_FWD_DEFINED__
typedef interface IWinMLOrtModelSchema IWinMLOrtModelSchema;

#endif 	/* __IWinMLOrtModelSchema_FWD_DEFINED__ */


#ifndef __IWinMLOrtNamedBindings_FWD_DEFINED__
#define __IWinMLOrtNamedBindings_FWD_DEFINED__
typedef interface IWinMLOrtNamedBindings IWinMLOrtNamedBindings;

#endif 	/* __IWinMLOrtNamedBindings_FWD_DEFINED__ */


#ifndef __IWinMLOrtCompatibility_FWD_DEFINED__
#define __IWinMLOrtCompatibility_FWD_DEFINED__
typedef interface IWinMLOrtCompatibility IWinMLOrtCompatibility;

#endif 	/* __IWinMLOrtCompatibility_FWD_DEFINED__ */


#ifndef __IWinMLOrtStageOptions_FWD_DEFINED__
#define __IWinMLOrtStageOptions_FWD_DEFINED__
typedef interface IWinMLOrtStageOptions IWinMLOrtStageOptions;

#endif 	/* __IWinMLOrtStageOptions_FWD_DEFINED__ */


#ifndef __IWinMLOrtStageDiagnostics_FWD_DEFINED__
#define __IWinMLOrtStageDiagnostics_FWD_DEFINED__
typedef interface IWinMLOrtStageDiagnostics IWinMLOrtStageDiagnostics;

#endif 	/* __IWinMLOrtStageDiagnostics_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLRuntime.h"

#ifdef __cplusplus
extern "C"{
#endif 


#ifndef __IWinMLOrtModelSchema_INTERFACE_DEFINED__
#define __IWinMLOrtModelSchema_INTERFACE_DEFINED__

/* interface IWinMLOrtModelSchema */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLOrtModelSchema;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("9451e992-e86b-411a-a4c0-f83d2a0e2a22")
    IWinMLOrtModelSchema : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetInputName( 
            /* [in] */ UINT32 index,
            /* [string][out] */ LPCWSTR *name) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE FindInputIndex( 
            /* [string][in] */ LPCWSTR name,
            /* [retval][out] */ UINT32 *index) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputName( 
            /* [in] */ UINT32 index,
            /* [string][out] */ LPCWSTR *name) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE FindOutputIndex( 
            /* [string][in] */ LPCWSTR name,
            /* [retval][out] */ UINT32 *index) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLOrtModelSchemaVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLOrtModelSchema * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLOrtModelSchema * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLOrtModelSchema * This);
        
        DECLSPEC_XFGVIRT(IWinMLOrtModelSchema, GetInputName)
        HRESULT ( STDMETHODCALLTYPE *GetInputName )( 
            IWinMLOrtModelSchema * This,
            /* [in] */ UINT32 index,
            /* [string][out] */ LPCWSTR *name);
        
        DECLSPEC_XFGVIRT(IWinMLOrtModelSchema, FindInputIndex)
        HRESULT ( STDMETHODCALLTYPE *FindInputIndex )( 
            IWinMLOrtModelSchema * This,
            /* [string][in] */ LPCWSTR name,
            /* [retval][out] */ UINT32 *index);
        
        DECLSPEC_XFGVIRT(IWinMLOrtModelSchema, GetOutputName)
        HRESULT ( STDMETHODCALLTYPE *GetOutputName )( 
            IWinMLOrtModelSchema * This,
            /* [in] */ UINT32 index,
            /* [string][out] */ LPCWSTR *name);
        
        DECLSPEC_XFGVIRT(IWinMLOrtModelSchema, FindOutputIndex)
        HRESULT ( STDMETHODCALLTYPE *FindOutputIndex )( 
            IWinMLOrtModelSchema * This,
            /* [string][in] */ LPCWSTR name,
            /* [retval][out] */ UINT32 *index);
        
        END_INTERFACE
    } IWinMLOrtModelSchemaVtbl;

    interface IWinMLOrtModelSchema
    {
        CONST_VTBL struct IWinMLOrtModelSchemaVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLOrtModelSchema_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLOrtModelSchema_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLOrtModelSchema_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLOrtModelSchema_GetInputName(This,index,name)	\
    ( (This)->lpVtbl -> GetInputName(This,index,name) ) 

#define IWinMLOrtModelSchema_FindInputIndex(This,name,index)	\
    ( (This)->lpVtbl -> FindInputIndex(This,name,index) ) 

#define IWinMLOrtModelSchema_GetOutputName(This,index,name)	\
    ( (This)->lpVtbl -> GetOutputName(This,index,name) ) 

#define IWinMLOrtModelSchema_FindOutputIndex(This,name,index)	\
    ( (This)->lpVtbl -> FindOutputIndex(This,name,index) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLOrtModelSchema_INTERFACE_DEFINED__ */


#ifndef __IWinMLOrtNamedBindings_INTERFACE_DEFINED__
#define __IWinMLOrtNamedBindings_INTERFACE_DEFINED__

/* interface IWinMLOrtNamedBindings */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLOrtNamedBindings;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("dc39b5f1-ba7a-48f1-b6d3-a3eebbf4b352")
    IWinMLOrtNamedBindings : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE BindInputByName( 
            /* [string][in] */ LPCWSTR name,
            /* [in] */ IWinMLTensor *tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE BindOutputByName( 
            /* [string][in] */ LPCWSTR name,
            /* [in] */ IWinMLTensor *tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetOutputByName( 
            /* [string][in] */ LPCWSTR name,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLOrtNamedBindingsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLOrtNamedBindings * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLOrtNamedBindings * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLOrtNamedBindings * This);
        
        DECLSPEC_XFGVIRT(IWinMLOrtNamedBindings, BindInputByName)
        HRESULT ( STDMETHODCALLTYPE *BindInputByName )( 
            IWinMLOrtNamedBindings * This,
            /* [string][in] */ LPCWSTR name,
            /* [in] */ IWinMLTensor *tensor);
        
        DECLSPEC_XFGVIRT(IWinMLOrtNamedBindings, BindOutputByName)
        HRESULT ( STDMETHODCALLTYPE *BindOutputByName )( 
            IWinMLOrtNamedBindings * This,
            /* [string][in] */ LPCWSTR name,
            /* [in] */ IWinMLTensor *tensor);
        
        DECLSPEC_XFGVIRT(IWinMLOrtNamedBindings, GetOutputByName)
        HRESULT ( STDMETHODCALLTYPE *GetOutputByName )( 
            IWinMLOrtNamedBindings * This,
            /* [string][in] */ LPCWSTR name,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        END_INTERFACE
    } IWinMLOrtNamedBindingsVtbl;

    interface IWinMLOrtNamedBindings
    {
        CONST_VTBL struct IWinMLOrtNamedBindingsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLOrtNamedBindings_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLOrtNamedBindings_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLOrtNamedBindings_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLOrtNamedBindings_BindInputByName(This,name,tensor)	\
    ( (This)->lpVtbl -> BindInputByName(This,name,tensor) ) 

#define IWinMLOrtNamedBindings_BindOutputByName(This,name,tensor)	\
    ( (This)->lpVtbl -> BindOutputByName(This,name,tensor) ) 

#define IWinMLOrtNamedBindings_GetOutputByName(This,name,tensor)	\
    ( (This)->lpVtbl -> GetOutputByName(This,name,tensor) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLOrtNamedBindings_INTERFACE_DEFINED__ */


#ifndef __IWinMLOrtCompatibility_INTERFACE_DEFINED__
#define __IWinMLOrtCompatibility_INTERFACE_DEFINED__

/* interface IWinMLOrtCompatibility */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLOrtCompatibility;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a7a04319-3b8a-496c-af93-96de30311f82")
    IWinMLOrtCompatibility : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateExecutionTarget( 
            /* [string][in] */ LPCWSTR registeredProviderName,
            /* [in] */ WINML_EXECUTION_TARGET_KIND kind,
            /* [unique][in] */ IWinMLExecutionTarget *hardwareTarget,
            /* [retval][out] */ IWinMLExecutionTarget **target) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLOrtCompatibilityVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLOrtCompatibility * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLOrtCompatibility * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLOrtCompatibility * This);
        
        DECLSPEC_XFGVIRT(IWinMLOrtCompatibility, CreateExecutionTarget)
        HRESULT ( STDMETHODCALLTYPE *CreateExecutionTarget )( 
            IWinMLOrtCompatibility * This,
            /* [string][in] */ LPCWSTR registeredProviderName,
            /* [in] */ WINML_EXECUTION_TARGET_KIND kind,
            /* [unique][in] */ IWinMLExecutionTarget *hardwareTarget,
            /* [retval][out] */ IWinMLExecutionTarget **target);
        
        END_INTERFACE
    } IWinMLOrtCompatibilityVtbl;

    interface IWinMLOrtCompatibility
    {
        CONST_VTBL struct IWinMLOrtCompatibilityVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLOrtCompatibility_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLOrtCompatibility_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLOrtCompatibility_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLOrtCompatibility_CreateExecutionTarget(This,registeredProviderName,kind,hardwareTarget,target)	\
    ( (This)->lpVtbl -> CreateExecutionTarget(This,registeredProviderName,kind,hardwareTarget,target) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLOrtCompatibility_INTERFACE_DEFINED__ */


#ifndef __IWinMLOrtStageOptions_INTERFACE_DEFINED__
#define __IWinMLOrtStageOptions_INTERFACE_DEFINED__

/* interface IWinMLOrtStageOptions */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLOrtStageOptions;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("dd8497cb-a415-49cd-89bc-75aa61516e8a")
    IWinMLOrtStageOptions : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetProviderOption( 
            /* [string][in] */ LPCWSTR key,
            /* [string][in] */ LPCWSTR value) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetSessionConfigEntry( 
            /* [string][in] */ LPCWSTR key,
            /* [string][in] */ LPCWSTR value) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetSharedContextGroup( 
            /* [string][in] */ LPCWSTR groupName) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ClearSharedContextGroup( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLOrtStageOptionsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLOrtStageOptions * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLOrtStageOptions * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLOrtStageOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageOptions, SetProviderOption)
        HRESULT ( STDMETHODCALLTYPE *SetProviderOption )( 
            IWinMLOrtStageOptions * This,
            /* [string][in] */ LPCWSTR key,
            /* [string][in] */ LPCWSTR value);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageOptions, SetSessionConfigEntry)
        HRESULT ( STDMETHODCALLTYPE *SetSessionConfigEntry )( 
            IWinMLOrtStageOptions * This,
            /* [string][in] */ LPCWSTR key,
            /* [string][in] */ LPCWSTR value);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageOptions, SetSharedContextGroup)
        HRESULT ( STDMETHODCALLTYPE *SetSharedContextGroup )( 
            IWinMLOrtStageOptions * This,
            /* [string][in] */ LPCWSTR groupName);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageOptions, ClearSharedContextGroup)
        HRESULT ( STDMETHODCALLTYPE *ClearSharedContextGroup )( 
            IWinMLOrtStageOptions * This);
        
        END_INTERFACE
    } IWinMLOrtStageOptionsVtbl;

    interface IWinMLOrtStageOptions
    {
        CONST_VTBL struct IWinMLOrtStageOptionsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLOrtStageOptions_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLOrtStageOptions_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLOrtStageOptions_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLOrtStageOptions_SetProviderOption(This,key,value)	\
    ( (This)->lpVtbl -> SetProviderOption(This,key,value) ) 

#define IWinMLOrtStageOptions_SetSessionConfigEntry(This,key,value)	\
    ( (This)->lpVtbl -> SetSessionConfigEntry(This,key,value) ) 

#define IWinMLOrtStageOptions_SetSharedContextGroup(This,groupName)	\
    ( (This)->lpVtbl -> SetSharedContextGroup(This,groupName) ) 

#define IWinMLOrtStageOptions_ClearSharedContextGroup(This)	\
    ( (This)->lpVtbl -> ClearSharedContextGroup(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLOrtStageOptions_INTERFACE_DEFINED__ */


#ifndef __IWinMLOrtStageDiagnostics_INTERFACE_DEFINED__
#define __IWinMLOrtStageDiagnostics_INTERFACE_DEFINED__

/* interface IWinMLOrtStageDiagnostics */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLOrtStageDiagnostics;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("9a146b25-52ae-4e21-b62b-005e5798e8eb")
    IWinMLOrtStageDiagnostics : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetRequestedProviderName( 
            /* [string][out] */ LPCWSTR *providerName) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetSelectedProviderName( 
            /* [string][out] */ LPCWSTR *providerName) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE IsProviderPinned( 
            /* [retval][out] */ BOOL *isPinned) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLOrtStageDiagnosticsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLOrtStageDiagnostics * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLOrtStageDiagnostics * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLOrtStageDiagnostics * This);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageDiagnostics, GetRequestedProviderName)
        HRESULT ( STDMETHODCALLTYPE *GetRequestedProviderName )( 
            IWinMLOrtStageDiagnostics * This,
            /* [string][out] */ LPCWSTR *providerName);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageDiagnostics, GetSelectedProviderName)
        HRESULT ( STDMETHODCALLTYPE *GetSelectedProviderName )( 
            IWinMLOrtStageDiagnostics * This,
            /* [string][out] */ LPCWSTR *providerName);
        
        DECLSPEC_XFGVIRT(IWinMLOrtStageDiagnostics, IsProviderPinned)
        HRESULT ( STDMETHODCALLTYPE *IsProviderPinned )( 
            IWinMLOrtStageDiagnostics * This,
            /* [retval][out] */ BOOL *isPinned);
        
        END_INTERFACE
    } IWinMLOrtStageDiagnosticsVtbl;

    interface IWinMLOrtStageDiagnostics
    {
        CONST_VTBL struct IWinMLOrtStageDiagnosticsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLOrtStageDiagnostics_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLOrtStageDiagnostics_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLOrtStageDiagnostics_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLOrtStageDiagnostics_GetRequestedProviderName(This,providerName)	\
    ( (This)->lpVtbl -> GetRequestedProviderName(This,providerName) ) 

#define IWinMLOrtStageDiagnostics_GetSelectedProviderName(This,providerName)	\
    ( (This)->lpVtbl -> GetSelectedProviderName(This,providerName) ) 

#define IWinMLOrtStageDiagnostics_IsProviderPinned(This,isPinned)	\
    ( (This)->lpVtbl -> IsProviderPinned(This,isPinned) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLOrtStageDiagnostics_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


