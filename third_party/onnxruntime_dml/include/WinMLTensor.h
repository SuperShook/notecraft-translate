

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLTensor.idl:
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

#ifndef __WinMLTensor_h__
#define __WinMLTensor_h__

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

#ifndef __IWinMLTensorDataLock_FWD_DEFINED__
#define __IWinMLTensorDataLock_FWD_DEFINED__
typedef interface IWinMLTensorDataLock IWinMLTensorDataLock;

#endif 	/* __IWinMLTensorDataLock_FWD_DEFINED__ */


#ifndef __IWinMLTensorSynchronizedDataLock_FWD_DEFINED__
#define __IWinMLTensorSynchronizedDataLock_FWD_DEFINED__
typedef interface IWinMLTensorSynchronizedDataLock IWinMLTensorSynchronizedDataLock;

#endif 	/* __IWinMLTensorSynchronizedDataLock_FWD_DEFINED__ */


#ifndef __IWinMLTensor_FWD_DEFINED__
#define __IWinMLTensor_FWD_DEFINED__
typedef interface IWinMLTensor IWinMLTensor;

#endif 	/* __IWinMLTensor_FWD_DEFINED__ */


#ifndef __IWinMLD3D12Tensor_FWD_DEFINED__
#define __IWinMLD3D12Tensor_FWD_DEFINED__
typedef interface IWinMLD3D12Tensor IWinMLD3D12Tensor;

#endif 	/* __IWinMLD3D12Tensor_FWD_DEFINED__ */


#ifndef __IWinMLTensorSynchronization_FWD_DEFINED__
#define __IWinMLTensorSynchronization_FWD_DEFINED__
typedef interface IWinMLTensorSynchronization IWinMLTensorSynchronization;

#endif 	/* __IWinMLTensorSynchronization_FWD_DEFINED__ */


#ifndef __IWinMLTensorHostReadback_FWD_DEFINED__
#define __IWinMLTensorHostReadback_FWD_DEFINED__
typedef interface IWinMLTensorHostReadback IWinMLTensorHostReadback;

#endif 	/* __IWinMLTensorHostReadback_FWD_DEFINED__ */


#ifndef __IWinMLMutableTensor_FWD_DEFINED__
#define __IWinMLMutableTensor_FWD_DEFINED__
typedef interface IWinMLMutableTensor IWinMLMutableTensor;

#endif 	/* __IWinMLMutableTensor_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "oaidl.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLTensor_0000_0000 */
/* [local] */ 

typedef 
enum WINML_TENSOR_DATA_TYPE
    {
        WINML_TENSOR_DATA_TYPE_UNDEFINED	= 0,
        WINML_TENSOR_DATA_TYPE_FLOAT32	= 1,
        WINML_TENSOR_DATA_TYPE_FLOAT16	= 2,
        WINML_TENSOR_DATA_TYPE_BFLOAT16	= 3,
        WINML_TENSOR_DATA_TYPE_INT8	= 4,
        WINML_TENSOR_DATA_TYPE_UINT8	= 5,
        WINML_TENSOR_DATA_TYPE_INT16	= 6,
        WINML_TENSOR_DATA_TYPE_UINT16	= 7,
        WINML_TENSOR_DATA_TYPE_INT32	= 8,
        WINML_TENSOR_DATA_TYPE_UINT32	= 9,
        WINML_TENSOR_DATA_TYPE_INT64	= 10,
        WINML_TENSOR_DATA_TYPE_UINT64	= 11,
        WINML_TENSOR_DATA_TYPE_FLOAT64	= 12,
        WINML_TENSOR_DATA_TYPE_BOOL	= 13,
        WINML_TENSOR_DATA_TYPE_INT4	= 14,
        WINML_TENSOR_DATA_TYPE_UINT4	= 15
    } 	WINML_TENSOR_DATA_TYPE;

typedef struct WINML_TENSOR_DESC
    {
    WINML_TENSOR_DATA_TYPE dataType;
    UINT32 dimensionCount;
    /* [size_is] */ const UINT64 *dimensions;
    } 	WINML_TENSOR_DESC;

typedef struct WINML_BUFFER_BINDING
    {
    IUnknown *resource;
    UINT64 offsetInBytes;
    UINT64 sizeInBytes;
    } 	WINML_BUFFER_BINDING;









typedef 
enum WINML_TENSOR_LOCK_MODE
    {
        WINML_TENSOR_LOCK_MODE_READ	= 1,
        WINML_TENSOR_LOCK_MODE_WRITE	= 2,
        WINML_TENSOR_LOCK_MODE_READ_WRITE	= 3
    } 	WINML_TENSOR_LOCK_MODE;

typedef 
enum WINML_TENSOR_LOCK_FLAGS
    {
        WINML_TENSOR_LOCK_FLAG_NONE	= 0,
        WINML_TENSOR_LOCK_FLAG_ALLOW_SYNCHRONIZED_CPU_ACCESS	= 0x1
    } 	WINML_TENSOR_LOCK_FLAGS;

typedef 
enum WINML_TENSOR_ACCESS_MODE
    {
        WINML_TENSOR_ACCESS_MODE_COPY	= 0,
        WINML_TENSOR_ACCESS_MODE_READ	= 1,
        WINML_TENSOR_ACCESS_MODE_READWRITE	= 2
    } 	WINML_TENSOR_ACCESS_MODE;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTensor_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTensor_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLTensorDataLock_INTERFACE_DEFINED__
#define __IWinMLTensorDataLock_INTERFACE_DEFINED__

/* interface IWinMLTensorDataLock */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTensorDataLock;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("7d2780ed-66b4-4fa5-a935-bae6d28082bd")
    IWinMLTensorDataLock : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetData( 
            /* [out] */ BYTE **data,
            /* [out] */ UINT64 *dataSizeInBytes) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTensorDataLockVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTensorDataLock * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTensorDataLock * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTensorDataLock * This);
        
        DECLSPEC_XFGVIRT(IWinMLTensorDataLock, GetData)
        HRESULT ( STDMETHODCALLTYPE *GetData )( 
            IWinMLTensorDataLock * This,
            /* [out] */ BYTE **data,
            /* [out] */ UINT64 *dataSizeInBytes);
        
        END_INTERFACE
    } IWinMLTensorDataLockVtbl;

    interface IWinMLTensorDataLock
    {
        CONST_VTBL struct IWinMLTensorDataLockVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTensorDataLock_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTensorDataLock_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTensorDataLock_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTensorDataLock_GetData(This,data,dataSizeInBytes)	\
    ( (This)->lpVtbl -> GetData(This,data,dataSizeInBytes) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTensorDataLock_INTERFACE_DEFINED__ */


#ifndef __IWinMLTensorSynchronizedDataLock_INTERFACE_DEFINED__
#define __IWinMLTensorSynchronizedDataLock_INTERFACE_DEFINED__

/* interface IWinMLTensorSynchronizedDataLock */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTensorSynchronizedDataLock;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("c1754906-62ce-46a2-a2fb-cc13cd10ffcd")
    IWinMLTensorSynchronizedDataLock : public IWinMLTensorDataLock
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Commit( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTensorSynchronizedDataLockVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTensorSynchronizedDataLock * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTensorSynchronizedDataLock * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTensorSynchronizedDataLock * This);
        
        DECLSPEC_XFGVIRT(IWinMLTensorDataLock, GetData)
        HRESULT ( STDMETHODCALLTYPE *GetData )( 
            IWinMLTensorSynchronizedDataLock * This,
            /* [out] */ BYTE **data,
            /* [out] */ UINT64 *dataSizeInBytes);
        
        DECLSPEC_XFGVIRT(IWinMLTensorSynchronizedDataLock, Commit)
        HRESULT ( STDMETHODCALLTYPE *Commit )( 
            IWinMLTensorSynchronizedDataLock * This);
        
        END_INTERFACE
    } IWinMLTensorSynchronizedDataLockVtbl;

    interface IWinMLTensorSynchronizedDataLock
    {
        CONST_VTBL struct IWinMLTensorSynchronizedDataLockVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTensorSynchronizedDataLock_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTensorSynchronizedDataLock_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTensorSynchronizedDataLock_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTensorSynchronizedDataLock_GetData(This,data,dataSizeInBytes)	\
    ( (This)->lpVtbl -> GetData(This,data,dataSizeInBytes) ) 


#define IWinMLTensorSynchronizedDataLock_Commit(This)	\
    ( (This)->lpVtbl -> Commit(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTensorSynchronizedDataLock_INTERFACE_DEFINED__ */


#ifndef __IWinMLTensor_INTERFACE_DEFINED__
#define __IWinMLTensor_INTERFACE_DEFINED__

/* interface IWinMLTensor */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTensor;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("22f5cf71-27be-4a1b-9087-1a36f7a230ad")
    IWinMLTensor : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetDesc( 
            /* [retval][out] */ WINML_TENSOR_DESC *desc) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Lock( 
            /* [in] */ WINML_TENSOR_LOCK_MODE mode,
            /* [in] */ WINML_TENSOR_LOCK_FLAGS flags,
            /* [retval][out] */ IWinMLTensorDataLock **dataLock) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTensorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTensor * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTensor * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTensor * This);
        
        DECLSPEC_XFGVIRT(IWinMLTensor, GetDesc)
        HRESULT ( STDMETHODCALLTYPE *GetDesc )( 
            IWinMLTensor * This,
            /* [retval][out] */ WINML_TENSOR_DESC *desc);
        
        DECLSPEC_XFGVIRT(IWinMLTensor, Lock)
        HRESULT ( STDMETHODCALLTYPE *Lock )( 
            IWinMLTensor * This,
            /* [in] */ WINML_TENSOR_LOCK_MODE mode,
            /* [in] */ WINML_TENSOR_LOCK_FLAGS flags,
            /* [retval][out] */ IWinMLTensorDataLock **dataLock);
        
        END_INTERFACE
    } IWinMLTensorVtbl;

    interface IWinMLTensor
    {
        CONST_VTBL struct IWinMLTensorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTensor_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTensor_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTensor_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTensor_GetDesc(This,desc)	\
    ( (This)->lpVtbl -> GetDesc(This,desc) ) 

#define IWinMLTensor_Lock(This,mode,flags,dataLock)	\
    ( (This)->lpVtbl -> Lock(This,mode,flags,dataLock) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTensor_INTERFACE_DEFINED__ */


#ifndef __IWinMLD3D12Tensor_INTERFACE_DEFINED__
#define __IWinMLD3D12Tensor_INTERFACE_DEFINED__

/* interface IWinMLD3D12Tensor */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLD3D12Tensor;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("37ac4145-5c22-4aa4-bdb2-d70f050849fb")
    IWinMLD3D12Tensor : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetBufferBinding( 
            /* [retval][out] */ WINML_BUFFER_BINDING *binding) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLD3D12TensorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLD3D12Tensor * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLD3D12Tensor * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLD3D12Tensor * This);
        
        DECLSPEC_XFGVIRT(IWinMLD3D12Tensor, GetBufferBinding)
        HRESULT ( STDMETHODCALLTYPE *GetBufferBinding )( 
            IWinMLD3D12Tensor * This,
            /* [retval][out] */ WINML_BUFFER_BINDING *binding);
        
        END_INTERFACE
    } IWinMLD3D12TensorVtbl;

    interface IWinMLD3D12Tensor
    {
        CONST_VTBL struct IWinMLD3D12TensorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLD3D12Tensor_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLD3D12Tensor_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLD3D12Tensor_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLD3D12Tensor_GetBufferBinding(This,binding)	\
    ( (This)->lpVtbl -> GetBufferBinding(This,binding) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLD3D12Tensor_INTERFACE_DEFINED__ */


#ifndef __IWinMLTensorSynchronization_INTERFACE_DEFINED__
#define __IWinMLTensorSynchronization_INTERFACE_DEFINED__

/* interface IWinMLTensorSynchronization */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTensorSynchronization;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("f457998f-22d4-48bf-aba0-a75ae59ab666")
    IWinMLTensorSynchronization : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetReadyFence( 
            /* [retval][out] */ IWinMLFence **readyFence) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE SetReadyFence( 
            /* [unique][in] */ IWinMLFence *readyFence) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTensorSynchronizationVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTensorSynchronization * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTensorSynchronization * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTensorSynchronization * This);
        
        DECLSPEC_XFGVIRT(IWinMLTensorSynchronization, GetReadyFence)
        HRESULT ( STDMETHODCALLTYPE *GetReadyFence )( 
            IWinMLTensorSynchronization * This,
            /* [retval][out] */ IWinMLFence **readyFence);
        
        DECLSPEC_XFGVIRT(IWinMLTensorSynchronization, SetReadyFence)
        HRESULT ( STDMETHODCALLTYPE *SetReadyFence )( 
            IWinMLTensorSynchronization * This,
            /* [unique][in] */ IWinMLFence *readyFence);
        
        END_INTERFACE
    } IWinMLTensorSynchronizationVtbl;

    interface IWinMLTensorSynchronization
    {
        CONST_VTBL struct IWinMLTensorSynchronizationVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTensorSynchronization_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTensorSynchronization_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTensorSynchronization_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTensorSynchronization_GetReadyFence(This,readyFence)	\
    ( (This)->lpVtbl -> GetReadyFence(This,readyFence) ) 

#define IWinMLTensorSynchronization_SetReadyFence(This,readyFence)	\
    ( (This)->lpVtbl -> SetReadyFence(This,readyFence) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTensorSynchronization_INTERFACE_DEFINED__ */


#ifndef __IWinMLTensorHostReadback_INTERFACE_DEFINED__
#define __IWinMLTensorHostReadback_INTERFACE_DEFINED__

/* interface IWinMLTensorHostReadback */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTensorHostReadback;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("63bc927b-9368-4095-b000-5a094fc23151")
    IWinMLTensorHostReadback : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SetHostReadbackEnabled( 
            /* [in] */ BOOL enabled) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetHostReadbackEnabled( 
            /* [retval][out] */ BOOL *enabled) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTensorHostReadbackVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTensorHostReadback * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTensorHostReadback * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTensorHostReadback * This);
        
        DECLSPEC_XFGVIRT(IWinMLTensorHostReadback, SetHostReadbackEnabled)
        HRESULT ( STDMETHODCALLTYPE *SetHostReadbackEnabled )( 
            IWinMLTensorHostReadback * This,
            /* [in] */ BOOL enabled);
        
        DECLSPEC_XFGVIRT(IWinMLTensorHostReadback, GetHostReadbackEnabled)
        HRESULT ( STDMETHODCALLTYPE *GetHostReadbackEnabled )( 
            IWinMLTensorHostReadback * This,
            /* [retval][out] */ BOOL *enabled);
        
        END_INTERFACE
    } IWinMLTensorHostReadbackVtbl;

    interface IWinMLTensorHostReadback
    {
        CONST_VTBL struct IWinMLTensorHostReadbackVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTensorHostReadback_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTensorHostReadback_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTensorHostReadback_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTensorHostReadback_SetHostReadbackEnabled(This,enabled)	\
    ( (This)->lpVtbl -> SetHostReadbackEnabled(This,enabled) ) 

#define IWinMLTensorHostReadback_GetHostReadbackEnabled(This,enabled)	\
    ( (This)->lpVtbl -> GetHostReadbackEnabled(This,enabled) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTensorHostReadback_INTERFACE_DEFINED__ */


#ifndef __IWinMLMutableTensor_INTERFACE_DEFINED__
#define __IWinMLMutableTensor_INTERFACE_DEFINED__

/* interface IWinMLMutableTensor */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLMutableTensor;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a7c3e1d4-6f82-4b59-9e1a-3d8c5f2a7b94")
    IWinMLMutableTensor : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CopyFrom( 
            /* [in] */ IWinMLTensor *source) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Fill( 
            /* [in] */ const void *value,
            /* [in] */ UINT32 valueSizeInBytes) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLMutableTensorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLMutableTensor * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLMutableTensor * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLMutableTensor * This);
        
        DECLSPEC_XFGVIRT(IWinMLMutableTensor, CopyFrom)
        HRESULT ( STDMETHODCALLTYPE *CopyFrom )( 
            IWinMLMutableTensor * This,
            /* [in] */ IWinMLTensor *source);
        
        DECLSPEC_XFGVIRT(IWinMLMutableTensor, Fill)
        HRESULT ( STDMETHODCALLTYPE *Fill )( 
            IWinMLMutableTensor * This,
            /* [in] */ const void *value,
            /* [in] */ UINT32 valueSizeInBytes);
        
        END_INTERFACE
    } IWinMLMutableTensorVtbl;

    interface IWinMLMutableTensor
    {
        CONST_VTBL struct IWinMLMutableTensorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLMutableTensor_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLMutableTensor_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLMutableTensor_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLMutableTensor_CopyFrom(This,source)	\
    ( (This)->lpVtbl -> CopyFrom(This,source) ) 

#define IWinMLMutableTensor_Fill(This,value,valueSizeInBytes)	\
    ( (This)->lpVtbl -> Fill(This,value,valueSizeInBytes) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLMutableTensor_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


