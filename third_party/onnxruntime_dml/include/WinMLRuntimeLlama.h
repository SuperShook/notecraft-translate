

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLRuntimeLlama.idl:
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

#ifndef __WinMLRuntimeLlama_h__
#define __WinMLRuntimeLlama_h__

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

#ifndef __IWinMLLlamaStageOptions_FWD_DEFINED__
#define __IWinMLLlamaStageOptions_FWD_DEFINED__
typedef interface IWinMLLlamaStageOptions IWinMLLlamaStageOptions;

#endif 	/* __IWinMLLlamaStageOptions_FWD_DEFINED__ */


#ifndef __IWinMLLlamaModelLoader_FWD_DEFINED__
#define __IWinMLLlamaModelLoader_FWD_DEFINED__
typedef interface IWinMLLlamaModelLoader IWinMLLlamaModelLoader;

#endif 	/* __IWinMLLlamaModelLoader_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLRuntime.h"

#ifdef __cplusplus
extern "C"{
#endif 


#ifndef __IWinMLLlamaStageOptions_INTERFACE_DEFINED__
#define __IWinMLLlamaStageOptions_INTERFACE_DEFINED__

/* interface IWinMLLlamaStageOptions */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLLlamaStageOptions;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("516a4e40-9d1a-4ef3-9d4e-fd6de35c5354")
    IWinMLLlamaStageOptions : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetThreadCount( 
            /* [in] */ UINT32 count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetThreadCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetBatchThreadCount( 
            /* [in] */ UINT32 count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetBatchThreadCount( 
            /* [retval][out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetMicroBatchSize( 
            /* [in] */ UINT32 count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetMicroBatchSize( 
            /* [retval][out] */ UINT32 *count) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLLlamaStageOptionsVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLLlamaStageOptions * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLLlamaStageOptions * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLLlamaStageOptions * This);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaStageOptions, SetThreadCount)
        HRESULT ( STDMETHODCALLTYPE *SetThreadCount )( 
            IWinMLLlamaStageOptions * This,
            /* [in] */ UINT32 count);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaStageOptions, GetThreadCount)
        HRESULT ( STDMETHODCALLTYPE *GetThreadCount )( 
            IWinMLLlamaStageOptions * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaStageOptions, SetBatchThreadCount)
        HRESULT ( STDMETHODCALLTYPE *SetBatchThreadCount )( 
            IWinMLLlamaStageOptions * This,
            /* [in] */ UINT32 count);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaStageOptions, GetBatchThreadCount)
        HRESULT ( STDMETHODCALLTYPE *GetBatchThreadCount )( 
            IWinMLLlamaStageOptions * This,
            /* [retval][out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaStageOptions, SetMicroBatchSize)
        HRESULT ( STDMETHODCALLTYPE *SetMicroBatchSize )( 
            IWinMLLlamaStageOptions * This,
            /* [in] */ UINT32 count);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaStageOptions, GetMicroBatchSize)
        HRESULT ( STDMETHODCALLTYPE *GetMicroBatchSize )( 
            IWinMLLlamaStageOptions * This,
            /* [retval][out] */ UINT32 *count);
        
        END_INTERFACE
    } IWinMLLlamaStageOptionsVtbl;

    interface IWinMLLlamaStageOptions
    {
        CONST_VTBL struct IWinMLLlamaStageOptionsVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLLlamaStageOptions_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLLlamaStageOptions_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLLlamaStageOptions_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLLlamaStageOptions_SetThreadCount(This,count)	\
    ( (This)->lpVtbl -> SetThreadCount(This,count) ) 

#define IWinMLLlamaStageOptions_GetThreadCount(This,count)	\
    ( (This)->lpVtbl -> GetThreadCount(This,count) ) 

#define IWinMLLlamaStageOptions_SetBatchThreadCount(This,count)	\
    ( (This)->lpVtbl -> SetBatchThreadCount(This,count) ) 

#define IWinMLLlamaStageOptions_GetBatchThreadCount(This,count)	\
    ( (This)->lpVtbl -> GetBatchThreadCount(This,count) ) 

#define IWinMLLlamaStageOptions_SetMicroBatchSize(This,count)	\
    ( (This)->lpVtbl -> SetMicroBatchSize(This,count) ) 

#define IWinMLLlamaStageOptions_GetMicroBatchSize(This,count)	\
    ( (This)->lpVtbl -> GetMicroBatchSize(This,count) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLLlamaStageOptions_INTERFACE_DEFINED__ */


#ifndef __IWinMLLlamaModelLoader_INTERFACE_DEFINED__
#define __IWinMLLlamaModelLoader_INTERFACE_DEFINED__

/* interface IWinMLLlamaModelLoader */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLLlamaModelLoader;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("b9725a87-e502-4be6-a9ae-1185fd9b77cc")
    IWinMLLlamaModelLoader : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE LoadModelFromFile( 
            /* [string][in] */ LPCWSTR path,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLLlamaModelLoaderVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLLlamaModelLoader * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLLlamaModelLoader * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLLlamaModelLoader * This);
        
        DECLSPEC_XFGVIRT(IWinMLLlamaModelLoader, LoadModelFromFile)
        HRESULT ( STDMETHODCALLTYPE *LoadModelFromFile )( 
            IWinMLLlamaModelLoader * This,
            /* [string][in] */ LPCWSTR path,
            /* [unique][in] */ IWinMLResourceMapReader *resources,
            /* [retval][out] */ IWinMLModel **model);
        
        END_INTERFACE
    } IWinMLLlamaModelLoaderVtbl;

    interface IWinMLLlamaModelLoader
    {
        CONST_VTBL struct IWinMLLlamaModelLoaderVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLLlamaModelLoader_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLLlamaModelLoader_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLLlamaModelLoader_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLLlamaModelLoader_LoadModelFromFile(This,path,resources,model)	\
    ( (This)->lpVtbl -> LoadModelFromFile(This,path,resources,model) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLLlamaModelLoader_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


