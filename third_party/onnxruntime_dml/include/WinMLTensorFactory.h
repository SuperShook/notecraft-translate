

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLTensorFactory.idl:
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

#ifndef __WinMLTensorFactory_h__
#define __WinMLTensorFactory_h__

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

#ifndef __IWinMLRawTensorFactory_FWD_DEFINED__
#define __IWinMLRawTensorFactory_FWD_DEFINED__
typedef interface IWinMLRawTensorFactory IWinMLRawTensorFactory;

#endif 	/* __IWinMLRawTensorFactory_FWD_DEFINED__ */


#ifndef __IWinMLImageTensorFactory_FWD_DEFINED__
#define __IWinMLImageTensorFactory_FWD_DEFINED__
typedef interface IWinMLImageTensorFactory IWinMLImageTensorFactory;

#endif 	/* __IWinMLImageTensorFactory_FWD_DEFINED__ */


#ifndef __IWinMLAudioTensorFactory_FWD_DEFINED__
#define __IWinMLAudioTensorFactory_FWD_DEFINED__
typedef interface IWinMLAudioTensorFactory IWinMLAudioTensorFactory;

#endif 	/* __IWinMLAudioTensorFactory_FWD_DEFINED__ */


#ifndef __IWinMLTextTensorFactory_FWD_DEFINED__
#define __IWinMLTextTensorFactory_FWD_DEFINED__
typedef interface IWinMLTextTensorFactory IWinMLTextTensorFactory;

#endif 	/* __IWinMLTextTensorFactory_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "oaidl.h"
#include "WinMLTensor.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLTensorFactory_0000_0000 */
/* [local] */ 

typedef 
enum WINML_TENSOR_LAYOUT_FORMAT
    {
        WINML_TENSOR_LAYOUT_FORMAT_UNSPECIFIED	= 0,
        WINML_TENSOR_LAYOUT_FORMAT_NCHW	= 1,
        WINML_TENSOR_LAYOUT_FORMAT_NHWC	= 2,
        WINML_TENSOR_LAYOUT_FORMAT_NCT	= 16,
        WINML_TENSOR_LAYOUT_FORMAT_NT	= 17,
        WINML_TENSOR_LAYOUT_FORMAT_NL	= 32
    } 	WINML_TENSOR_LAYOUT_FORMAT;

typedef 
enum WINML_TENSOR_CHANNEL_ORDER
    {
        WINML_TENSOR_CHANNEL_ORDER_UNSPECIFIED	= 0,
        WINML_TENSOR_CHANNEL_ORDER_RGB	= 1,
        WINML_TENSOR_CHANNEL_ORDER_BGR	= 2,
        WINML_TENSOR_CHANNEL_ORDER_GRAY	= 3,
        WINML_TENSOR_CHANNEL_ORDER_RGBA	= 4,
        WINML_TENSOR_CHANNEL_ORDER_BGRA	= 5
    } 	WINML_TENSOR_CHANNEL_ORDER;

typedef 
enum WINML_IMAGE_RESIZE_MODE
    {
        WINML_IMAGE_RESIZE_MODE_STRETCH	= 0,
        WINML_IMAGE_RESIZE_MODE_CENTER_CROP	= 1,
        WINML_IMAGE_RESIZE_MODE_LETTERBOX	= 2
    } 	WINML_IMAGE_RESIZE_MODE;

typedef 
enum WINML_TENSOR_QUANTIZATION_MODE
    {
        WINML_TENSOR_QUANTIZATION_MODE_NONE	= 0,
        WINML_TENSOR_QUANTIZATION_MODE_SYMMETRIC_PER_TENSOR	= 1,
        WINML_TENSOR_QUANTIZATION_MODE_ZERO_POINT_AFFINE	= 2,
        WINML_TENSOR_QUANTIZATION_MODE_RAW	= 3
    } 	WINML_TENSOR_QUANTIZATION_MODE;

typedef struct WINML_TENSOR_NORMALIZATION
    {
    FLOAT scale[ 4 ];
    FLOAT mean[ 4 ];
    } 	WINML_TENSOR_NORMALIZATION;

typedef struct WINML_TENSOR_QUANTIZATION
    {
    WINML_TENSOR_QUANTIZATION_MODE mode;
    UINT32 scaleCount;
    const FLOAT *scales;
    UINT32 zeroPointCount;
    const FLOAT *zeroPoints;
    } 	WINML_TENSOR_QUANTIZATION;

typedef struct WINML_IMAGE_TENSOR_DESC
    {
    WINML_TENSOR_DATA_TYPE dataType;
    WINML_TENSOR_LAYOUT_FORMAT layout;
    WINML_TENSOR_CHANNEL_ORDER channelOrder;
    UINT32 batchSize;
    UINT32 channels;
    UINT32 width;
    UINT32 height;
    WINML_IMAGE_RESIZE_MODE resizeMode;
    FLOAT letterboxValue[ 4 ];
    WINML_TENSOR_NORMALIZATION normalization;
    const WINML_TENSOR_QUANTIZATION *quantization;
    } 	WINML_IMAGE_TENSOR_DESC;

typedef struct WINML_AUDIO_TENSOR_DESC
    {
    WINML_TENSOR_DATA_TYPE dataType;
    WINML_TENSOR_LAYOUT_FORMAT layout;
    UINT32 sampleRate;
    UINT32 channels;
    UINT32 windowFrames;
    UINT32 hopFrames;
    } 	WINML_AUDIO_TENSOR_DESC;

typedef struct WINML_TOKEN_TENSOR_DESC
    {
    WINML_TENSOR_DATA_TYPE dataType;
    UINT32 batchSize;
    } 	WINML_TOKEN_TENSOR_DESC;

typedef struct WINML_VIDEO_FRAME_METADATA
    {
    UINT32 sourceWidth;
    UINT32 sourceHeight;
    UINT32 sourceStride;
    INT64 timestamp100Ns;
    INT64 duration100Ns;
    } 	WINML_VIDEO_FRAME_METADATA;



extern RPC_IF_HANDLE __MIDL_itf_WinMLTensorFactory_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTensorFactory_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLRawTensorFactory_INTERFACE_DEFINED__
#define __IWinMLRawTensorFactory_INTERFACE_DEFINED__

/* interface IWinMLRawTensorFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLRawTensorFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("b1c61714-e327-445e-b524-33e46e986fc0")
    IWinMLRawTensorFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateTensor( 
            /* [in] */ const WINML_TENSOR_DESC *desc,
            /* [unique][size_is][in] */ const void *data,
            /* [in] */ UINT64 byteCount,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateTensorFromBuffer( 
            /* [in] */ const WINML_TENSOR_DESC *desc,
            /* [in] */ const WINML_BUFFER_BINDING *binding,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateTensorFromRawBuffer( 
            /* [in] */ const WINML_TENSOR_DESC *desc,
            /* [size_is][in] */ BYTE *data,
            /* [in] */ UINT64 byteCount,
            /* [in] */ WINML_TENSOR_ACCESS_MODE accessMode,
            /* [unique][in] */ IUnknown *lifetimeKeepAlive,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateTensorFromRegion( 
            /* [in] */ IWinMLTensor *source,
            /* [size_is][in] */ const UINT32 *starts,
            /* [size_is][in] */ const UINT32 *extents,
            /* [in] */ UINT32 axisCount,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLRawTensorFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLRawTensorFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLRawTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLRawTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLRawTensorFactory, CreateTensor)
        HRESULT ( STDMETHODCALLTYPE *CreateTensor )( 
            IWinMLRawTensorFactory * This,
            /* [in] */ const WINML_TENSOR_DESC *desc,
            /* [unique][size_is][in] */ const void *data,
            /* [in] */ UINT64 byteCount,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLRawTensorFactory, CreateTensorFromBuffer)
        HRESULT ( STDMETHODCALLTYPE *CreateTensorFromBuffer )( 
            IWinMLRawTensorFactory * This,
            /* [in] */ const WINML_TENSOR_DESC *desc,
            /* [in] */ const WINML_BUFFER_BINDING *binding,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLRawTensorFactory, CreateTensorFromRawBuffer)
        HRESULT ( STDMETHODCALLTYPE *CreateTensorFromRawBuffer )( 
            IWinMLRawTensorFactory * This,
            /* [in] */ const WINML_TENSOR_DESC *desc,
            /* [size_is][in] */ BYTE *data,
            /* [in] */ UINT64 byteCount,
            /* [in] */ WINML_TENSOR_ACCESS_MODE accessMode,
            /* [unique][in] */ IUnknown *lifetimeKeepAlive,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLRawTensorFactory, CreateTensorFromRegion)
        HRESULT ( STDMETHODCALLTYPE *CreateTensorFromRegion )( 
            IWinMLRawTensorFactory * This,
            /* [in] */ IWinMLTensor *source,
            /* [size_is][in] */ const UINT32 *starts,
            /* [size_is][in] */ const UINT32 *extents,
            /* [in] */ UINT32 axisCount,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        END_INTERFACE
    } IWinMLRawTensorFactoryVtbl;

    interface IWinMLRawTensorFactory
    {
        CONST_VTBL struct IWinMLRawTensorFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLRawTensorFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLRawTensorFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLRawTensorFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLRawTensorFactory_CreateTensor(This,desc,data,byteCount,tensor)	\
    ( (This)->lpVtbl -> CreateTensor(This,desc,data,byteCount,tensor) ) 

#define IWinMLRawTensorFactory_CreateTensorFromBuffer(This,desc,binding,tensor)	\
    ( (This)->lpVtbl -> CreateTensorFromBuffer(This,desc,binding,tensor) ) 

#define IWinMLRawTensorFactory_CreateTensorFromRawBuffer(This,desc,data,byteCount,accessMode,lifetimeKeepAlive,tensor)	\
    ( (This)->lpVtbl -> CreateTensorFromRawBuffer(This,desc,data,byteCount,accessMode,lifetimeKeepAlive,tensor) ) 

#define IWinMLRawTensorFactory_CreateTensorFromRegion(This,source,starts,extents,axisCount,tensor)	\
    ( (This)->lpVtbl -> CreateTensorFromRegion(This,source,starts,extents,axisCount,tensor) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLRawTensorFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLImageTensorFactory_INTERFACE_DEFINED__
#define __IWinMLImageTensorFactory_INTERFACE_DEFINED__

/* interface IWinMLImageTensorFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLImageTensorFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("58c7f0e1-0c74-4fa5-a949-9bbca2f72164")
    IWinMLImageTensorFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateTensorFromImageMemory( 
            /* [size_is][in] */ const BYTE *pixels,
            /* [in] */ UINT64 byteCount,
            /* [in] */ UINT32 width,
            /* [in] */ UINT32 height,
            /* [in] */ UINT32 rowPitch,
            /* [in] */ UINT32 sourceFormat,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE WriteTensorFromImageMemory( 
            /* [size_is][in] */ const BYTE *pixels,
            /* [in] */ UINT64 byteCount,
            /* [in] */ UINT32 width,
            /* [in] */ UINT32 height,
            /* [in] */ UINT32 rowPitch,
            /* [in] */ UINT32 sourceFormat,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [in] */ IWinMLTensor *destination) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE WriteImageMemoryFromTensor( 
            /* [in] */ IWinMLTensor *tensor,
            /* [in] */ UINT32 width,
            /* [in] */ UINT32 height,
            /* [in] */ UINT32 rowPitch,
            /* [in] */ UINT32 destinationFormat,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [size_is][out] */ BYTE *pixels,
            /* [in] */ UINT64 byteCount) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateTensorFromMFSampleNV12( 
            /* [in] */ IUnknown *sample,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [in] */ const WINML_VIDEO_FRAME_METADATA *metadata,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE WriteTensorFromMFSampleNV12( 
            /* [in] */ IUnknown *sample,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [in] */ const WINML_VIDEO_FRAME_METADATA *metadata,
            /* [in] */ IWinMLTensor *destination) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateMFSampleFromTensorNV12( 
            /* [in] */ IWinMLTensor *tensor,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [unique][in] */ const WINML_VIDEO_FRAME_METADATA *metadata,
            /* [unique][in] */ IUnknown *mediaType,
            /* [retval][out] */ IUnknown **sample) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLImageTensorFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLImageTensorFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLImageTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLImageTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLImageTensorFactory, CreateTensorFromImageMemory)
        HRESULT ( STDMETHODCALLTYPE *CreateTensorFromImageMemory )( 
            IWinMLImageTensorFactory * This,
            /* [size_is][in] */ const BYTE *pixels,
            /* [in] */ UINT64 byteCount,
            /* [in] */ UINT32 width,
            /* [in] */ UINT32 height,
            /* [in] */ UINT32 rowPitch,
            /* [in] */ UINT32 sourceFormat,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLImageTensorFactory, WriteTensorFromImageMemory)
        HRESULT ( STDMETHODCALLTYPE *WriteTensorFromImageMemory )( 
            IWinMLImageTensorFactory * This,
            /* [size_is][in] */ const BYTE *pixels,
            /* [in] */ UINT64 byteCount,
            /* [in] */ UINT32 width,
            /* [in] */ UINT32 height,
            /* [in] */ UINT32 rowPitch,
            /* [in] */ UINT32 sourceFormat,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [in] */ IWinMLTensor *destination);
        
        DECLSPEC_XFGVIRT(IWinMLImageTensorFactory, WriteImageMemoryFromTensor)
        HRESULT ( STDMETHODCALLTYPE *WriteImageMemoryFromTensor )( 
            IWinMLImageTensorFactory * This,
            /* [in] */ IWinMLTensor *tensor,
            /* [in] */ UINT32 width,
            /* [in] */ UINT32 height,
            /* [in] */ UINT32 rowPitch,
            /* [in] */ UINT32 destinationFormat,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [size_is][out] */ BYTE *pixels,
            /* [in] */ UINT64 byteCount);
        
        DECLSPEC_XFGVIRT(IWinMLImageTensorFactory, CreateTensorFromMFSampleNV12)
        HRESULT ( STDMETHODCALLTYPE *CreateTensorFromMFSampleNV12 )( 
            IWinMLImageTensorFactory * This,
            /* [in] */ IUnknown *sample,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [in] */ const WINML_VIDEO_FRAME_METADATA *metadata,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLImageTensorFactory, WriteTensorFromMFSampleNV12)
        HRESULT ( STDMETHODCALLTYPE *WriteTensorFromMFSampleNV12 )( 
            IWinMLImageTensorFactory * This,
            /* [in] */ IUnknown *sample,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [in] */ const WINML_VIDEO_FRAME_METADATA *metadata,
            /* [in] */ IWinMLTensor *destination);
        
        DECLSPEC_XFGVIRT(IWinMLImageTensorFactory, CreateMFSampleFromTensorNV12)
        HRESULT ( STDMETHODCALLTYPE *CreateMFSampleFromTensorNV12 )( 
            IWinMLImageTensorFactory * This,
            /* [in] */ IWinMLTensor *tensor,
            /* [in] */ const WINML_IMAGE_TENSOR_DESC *desc,
            /* [unique][in] */ const WINML_VIDEO_FRAME_METADATA *metadata,
            /* [unique][in] */ IUnknown *mediaType,
            /* [retval][out] */ IUnknown **sample);
        
        END_INTERFACE
    } IWinMLImageTensorFactoryVtbl;

    interface IWinMLImageTensorFactory
    {
        CONST_VTBL struct IWinMLImageTensorFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLImageTensorFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLImageTensorFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLImageTensorFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLImageTensorFactory_CreateTensorFromImageMemory(This,pixels,byteCount,width,height,rowPitch,sourceFormat,desc,tensor)	\
    ( (This)->lpVtbl -> CreateTensorFromImageMemory(This,pixels,byteCount,width,height,rowPitch,sourceFormat,desc,tensor) ) 

#define IWinMLImageTensorFactory_WriteTensorFromImageMemory(This,pixels,byteCount,width,height,rowPitch,sourceFormat,desc,destination)	\
    ( (This)->lpVtbl -> WriteTensorFromImageMemory(This,pixels,byteCount,width,height,rowPitch,sourceFormat,desc,destination) ) 

#define IWinMLImageTensorFactory_WriteImageMemoryFromTensor(This,tensor,width,height,rowPitch,destinationFormat,desc,pixels,byteCount)	\
    ( (This)->lpVtbl -> WriteImageMemoryFromTensor(This,tensor,width,height,rowPitch,destinationFormat,desc,pixels,byteCount) ) 

#define IWinMLImageTensorFactory_CreateTensorFromMFSampleNV12(This,sample,desc,metadata,tensor)	\
    ( (This)->lpVtbl -> CreateTensorFromMFSampleNV12(This,sample,desc,metadata,tensor) ) 

#define IWinMLImageTensorFactory_WriteTensorFromMFSampleNV12(This,sample,desc,metadata,destination)	\
    ( (This)->lpVtbl -> WriteTensorFromMFSampleNV12(This,sample,desc,metadata,destination) ) 

#define IWinMLImageTensorFactory_CreateMFSampleFromTensorNV12(This,tensor,desc,metadata,mediaType,sample)	\
    ( (This)->lpVtbl -> CreateMFSampleFromTensorNV12(This,tensor,desc,metadata,mediaType,sample) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLImageTensorFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLAudioTensorFactory_INTERFACE_DEFINED__
#define __IWinMLAudioTensorFactory_INTERFACE_DEFINED__

/* interface IWinMLAudioTensorFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLAudioTensorFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("f4b903e0-c0d8-410b-88ce-daef8054e582")
    IWinMLAudioTensorFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateTensorFromPcm( 
            /* [size_is][in] */ const BYTE *samples,
            /* [in] */ UINT64 byteCount,
            /* [size_is][in] */ const BYTE *format,
            /* [in] */ UINT32 formatSize,
            /* [in] */ const WINML_AUDIO_TENSOR_DESC *desc,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE WriteTensorToPcm( 
            /* [in] */ IWinMLTensor *tensor,
            /* [size_is][in] */ const BYTE *format,
            /* [in] */ UINT32 formatSize,
            /* [size_is][out] */ BYTE *samples,
            /* [in] */ UINT64 byteCount) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLAudioTensorFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLAudioTensorFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLAudioTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLAudioTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLAudioTensorFactory, CreateTensorFromPcm)
        HRESULT ( STDMETHODCALLTYPE *CreateTensorFromPcm )( 
            IWinMLAudioTensorFactory * This,
            /* [size_is][in] */ const BYTE *samples,
            /* [in] */ UINT64 byteCount,
            /* [size_is][in] */ const BYTE *format,
            /* [in] */ UINT32 formatSize,
            /* [in] */ const WINML_AUDIO_TENSOR_DESC *desc,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLAudioTensorFactory, WriteTensorToPcm)
        HRESULT ( STDMETHODCALLTYPE *WriteTensorToPcm )( 
            IWinMLAudioTensorFactory * This,
            /* [in] */ IWinMLTensor *tensor,
            /* [size_is][in] */ const BYTE *format,
            /* [in] */ UINT32 formatSize,
            /* [size_is][out] */ BYTE *samples,
            /* [in] */ UINT64 byteCount);
        
        END_INTERFACE
    } IWinMLAudioTensorFactoryVtbl;

    interface IWinMLAudioTensorFactory
    {
        CONST_VTBL struct IWinMLAudioTensorFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLAudioTensorFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLAudioTensorFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLAudioTensorFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLAudioTensorFactory_CreateTensorFromPcm(This,samples,byteCount,format,formatSize,desc,tensor)	\
    ( (This)->lpVtbl -> CreateTensorFromPcm(This,samples,byteCount,format,formatSize,desc,tensor) ) 

#define IWinMLAudioTensorFactory_WriteTensorToPcm(This,tensor,format,formatSize,samples,byteCount)	\
    ( (This)->lpVtbl -> WriteTensorToPcm(This,tensor,format,formatSize,samples,byteCount) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLAudioTensorFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLTextTensorFactory_INTERFACE_DEFINED__
#define __IWinMLTextTensorFactory_INTERFACE_DEFINED__

/* interface IWinMLTextTensorFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTextTensorFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("4c69327b-62ed-40f7-84d4-dfdf8df2a3ba")
    IWinMLTextTensorFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE CreateTokenTensor( 
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ UINT32 tokenCount,
            /* [in] */ const WINML_TOKEN_TENSOR_DESC *desc,
            /* [retval][out] */ IWinMLTensor **tensor) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ReadTokenIdsFromTensor( 
            /* [in] */ IWinMLTensor *tensor,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTextTensorFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTextTensorFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTextTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTextTensorFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLTextTensorFactory, CreateTokenTensor)
        HRESULT ( STDMETHODCALLTYPE *CreateTokenTensor )( 
            IWinMLTextTensorFactory * This,
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ UINT32 tokenCount,
            /* [in] */ const WINML_TOKEN_TENSOR_DESC *desc,
            /* [retval][out] */ IWinMLTensor **tensor);
        
        DECLSPEC_XFGVIRT(IWinMLTextTensorFactory, ReadTokenIdsFromTensor)
        HRESULT ( STDMETHODCALLTYPE *ReadTokenIdsFromTensor )( 
            IWinMLTextTensorFactory * This,
            /* [in] */ IWinMLTensor *tensor,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        END_INTERFACE
    } IWinMLTextTensorFactoryVtbl;

    interface IWinMLTextTensorFactory
    {
        CONST_VTBL struct IWinMLTextTensorFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTextTensorFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTextTensorFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTextTensorFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTextTensorFactory_CreateTokenTensor(This,tokenIds,tokenCount,desc,tensor)	\
    ( (This)->lpVtbl -> CreateTokenTensor(This,tokenIds,tokenCount,desc,tensor) ) 

#define IWinMLTextTensorFactory_ReadTokenIdsFromTensor(This,tensor,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> ReadTokenIdsFromTensor(This,tensor,tokenCount,tokenIds) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTextTensorFactory_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


