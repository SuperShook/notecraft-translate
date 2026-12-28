

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for C:\__w\1\s\src\runtime\WinMLTasks\idl\WinMLTasksRuntime.idl:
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

#ifndef __WinMLTasksRuntime_h__
#define __WinMLTasksRuntime_h__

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

#ifndef __IWinMLCancellationSource_FWD_DEFINED__
#define __IWinMLCancellationSource_FWD_DEFINED__
typedef interface IWinMLCancellationSource IWinMLCancellationSource;

#endif 	/* __IWinMLCancellationSource_FWD_DEFINED__ */


#ifndef __IWinMLTaskRuntimeIdentity_FWD_DEFINED__
#define __IWinMLTaskRuntimeIdentity_FWD_DEFINED__
typedef interface IWinMLTaskRuntimeIdentity IWinMLTaskRuntimeIdentity;

#endif 	/* __IWinMLTaskRuntimeIdentity_FWD_DEFINED__ */


#ifndef __IWinMLTasks_FWD_DEFINED__
#define __IWinMLTasks_FWD_DEFINED__
typedef interface IWinMLTasks IWinMLTasks;

#endif 	/* __IWinMLTasks_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLRuntime.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLTasksRuntime_0000_0000 */
/* [local] */ 

#include <WinMLRuntime.h>




typedef 
enum WINML_COMPILED_PROGRAM_STORAGE
    {
        WINML_COMPILED_PROGRAM_STORAGE_PROGRAMS	= 0,
        WINML_COMPILED_PROGRAM_STORAGE_PROGRAMS_AND_WEIGHTS	= 1
    } 	WINML_COMPILED_PROGRAM_STORAGE;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTasksRuntime_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTasksRuntime_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLCancellationSource_INTERFACE_DEFINED__
#define __IWinMLCancellationSource_INTERFACE_DEFINED__

/* interface IWinMLCancellationSource */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLCancellationSource;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("73d2a066-e0df-44e2-b6d4-176fda0bd38f")
    IWinMLCancellationSource : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Cancel( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetIsCanceled( 
            /* [retval][out] */ BOOL *isCanceled) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLCancellationSourceVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLCancellationSource * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLCancellationSource * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLCancellationSource * This);
        
        DECLSPEC_XFGVIRT(IWinMLCancellationSource, Cancel)
        HRESULT ( STDMETHODCALLTYPE *Cancel )( 
            IWinMLCancellationSource * This);
        
        DECLSPEC_XFGVIRT(IWinMLCancellationSource, GetIsCanceled)
        HRESULT ( STDMETHODCALLTYPE *GetIsCanceled )( 
            IWinMLCancellationSource * This,
            /* [retval][out] */ BOOL *isCanceled);
        
        END_INTERFACE
    } IWinMLCancellationSourceVtbl;

    interface IWinMLCancellationSource
    {
        CONST_VTBL struct IWinMLCancellationSourceVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLCancellationSource_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLCancellationSource_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLCancellationSource_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLCancellationSource_Cancel(This)	\
    ( (This)->lpVtbl -> Cancel(This) ) 

#define IWinMLCancellationSource_GetIsCanceled(This,isCanceled)	\
    ( (This)->lpVtbl -> GetIsCanceled(This,isCanceled) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLCancellationSource_INTERFACE_DEFINED__ */


#ifndef __IWinMLTaskRuntimeIdentity_INTERFACE_DEFINED__
#define __IWinMLTaskRuntimeIdentity_INTERFACE_DEFINED__

/* interface IWinMLTaskRuntimeIdentity */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTaskRuntimeIdentity;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d666f197-8e5f-4815-a768-a637499b49e5")
    IWinMLTaskRuntimeIdentity : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetRuntime( 
            /* [retval][out] */ IWinMLRuntime **runtime) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTaskRuntimeIdentityVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTaskRuntimeIdentity * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTaskRuntimeIdentity * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTaskRuntimeIdentity * This);
        
        DECLSPEC_XFGVIRT(IWinMLTaskRuntimeIdentity, GetRuntime)
        HRESULT ( STDMETHODCALLTYPE *GetRuntime )( 
            IWinMLTaskRuntimeIdentity * This,
            /* [retval][out] */ IWinMLRuntime **runtime);
        
        END_INTERFACE
    } IWinMLTaskRuntimeIdentityVtbl;

    interface IWinMLTaskRuntimeIdentity
    {
        CONST_VTBL struct IWinMLTaskRuntimeIdentityVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTaskRuntimeIdentity_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTaskRuntimeIdentity_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTaskRuntimeIdentity_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTaskRuntimeIdentity_GetRuntime(This,runtime)	\
    ( (This)->lpVtbl -> GetRuntime(This,runtime) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTaskRuntimeIdentity_INTERFACE_DEFINED__ */


#ifndef __IWinMLTasks_INTERFACE_DEFINED__
#define __IWinMLTasks_INTERFACE_DEFINED__

/* interface IWinMLTasks */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTasks;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("ff52923a-26c1-4c72-8e02-97a8b340eb15")
    IWinMLTasks : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetRuntime( 
            /* [retval][out] */ IWinMLRuntime **runtime) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateCancellationSource( 
            /* [retval][out] */ IWinMLCancellationSource **cancellation) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTasksVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTasks * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTasks * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTasks * This);
        
        DECLSPEC_XFGVIRT(IWinMLTasks, GetRuntime)
        HRESULT ( STDMETHODCALLTYPE *GetRuntime )( 
            IWinMLTasks * This,
            /* [retval][out] */ IWinMLRuntime **runtime);
        
        DECLSPEC_XFGVIRT(IWinMLTasks, CreateCancellationSource)
        HRESULT ( STDMETHODCALLTYPE *CreateCancellationSource )( 
            IWinMLTasks * This,
            /* [retval][out] */ IWinMLCancellationSource **cancellation);
        
        END_INTERFACE
    } IWinMLTasksVtbl;

    interface IWinMLTasks
    {
        CONST_VTBL struct IWinMLTasksVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTasks_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTasks_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTasks_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTasks_GetRuntime(This,runtime)	\
    ( (This)->lpVtbl -> GetRuntime(This,runtime) ) 

#define IWinMLTasks_CreateCancellationSource(This,cancellation)	\
    ( (This)->lpVtbl -> CreateCancellationSource(This,cancellation) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTasks_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


