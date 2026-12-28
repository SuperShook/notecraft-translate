

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLTokenizer.idl:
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

#ifndef __WinMLTokenizer_h__
#define __WinMLTokenizer_h__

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

#ifndef __IWinMLTokenizer_FWD_DEFINED__
#define __IWinMLTokenizer_FWD_DEFINED__
typedef interface IWinMLTokenizer IWinMLTokenizer;

#endif 	/* __IWinMLTokenizer_FWD_DEFINED__ */


#ifndef __IWinMLTokenizerDecoder_FWD_DEFINED__
#define __IWinMLTokenizerDecoder_FWD_DEFINED__
typedef interface IWinMLTokenizerDecoder IWinMLTokenizerDecoder;

#endif 	/* __IWinMLTokenizerDecoder_FWD_DEFINED__ */


#ifndef __IWinMLConversationFormatter_FWD_DEFINED__
#define __IWinMLConversationFormatter_FWD_DEFINED__
typedef interface IWinMLConversationFormatter IWinMLConversationFormatter;

#endif 	/* __IWinMLConversationFormatter_FWD_DEFINED__ */


#ifndef __IWinMLTokenizerMetadata_FWD_DEFINED__
#define __IWinMLTokenizerMetadata_FWD_DEFINED__
typedef interface IWinMLTokenizerMetadata IWinMLTokenizerMetadata;

#endif 	/* __IWinMLTokenizerMetadata_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLTokenizer_0000_0000 */
/* [local] */ 

typedef struct WINML_CHAT_MESSAGE
    {
    /* [string] */ LPCWSTR role;
    /* [string] */ LPCWSTR content;
    } 	WINML_CHAT_MESSAGE;

#define WINML_CHAT_ROLE_SYSTEM    L"system"
#define WINML_CHAT_ROLE_DEVELOPER L"developer"
#define WINML_CHAT_ROLE_USER      L"user"
#define WINML_CHAT_ROLE_ASSISTANT L"assistant"
#define WINML_CHAT_ROLE_TOOL      L"tool"
typedef 
enum WINML_TOKENIZER_ENCODE_FLAGS
    {
        WINML_TOKENIZER_ENCODE_FLAG_NONE	= 0,
        WINML_TOKENIZER_ENCODE_FLAG_ADD_SPECIAL_TOKENS	= 0x1
    } 	WINML_TOKENIZER_ENCODE_FLAGS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_TOKENIZER_ENCODE_FLAGS);
typedef 
enum WINML_TOKENIZER_DECODE_FLAGS
    {
        WINML_TOKENIZER_DECODE_FLAG_NONE	= 0,
        WINML_TOKENIZER_DECODE_FLAG_SKIP_SPECIAL_TOKENS	= 0x1
    } 	WINML_TOKENIZER_DECODE_FLAGS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_TOKENIZER_DECODE_FLAGS);



extern RPC_IF_HANDLE __MIDL_itf_WinMLTokenizer_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTokenizer_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLTokenizer_INTERFACE_DEFINED__
#define __IWinMLTokenizer_INTERFACE_DEFINED__

/* interface IWinMLTokenizer */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTokenizer;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a7c1d5e3-9f48-4b62-8d1a-3e5c7f2b0a94")
    IWinMLTokenizer : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Encode( 
            /* [string][in] */ LPCWSTR text,
            /* [in] */ WINML_TOKENIZER_ENCODE_FLAGS flags,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Decode( 
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ UINT32 tokenCount,
            /* [in] */ WINML_TOKENIZER_DECODE_FLAGS flags,
            /* [string][out] */ LPWSTR *text) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateDecoder( 
            /* [retval][out] */ IWinMLTokenizerDecoder **decoder) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTokenizerVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTokenizer * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTokenizer * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTokenizer * This);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizer, Encode)
        HRESULT ( STDMETHODCALLTYPE *Encode )( 
            IWinMLTokenizer * This,
            /* [string][in] */ LPCWSTR text,
            /* [in] */ WINML_TOKENIZER_ENCODE_FLAGS flags,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizer, Decode)
        HRESULT ( STDMETHODCALLTYPE *Decode )( 
            IWinMLTokenizer * This,
            /* [size_is][in] */ const UINT32 *tokenIds,
            /* [in] */ UINT32 tokenCount,
            /* [in] */ WINML_TOKENIZER_DECODE_FLAGS flags,
            /* [string][out] */ LPWSTR *text);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizer, CreateDecoder)
        HRESULT ( STDMETHODCALLTYPE *CreateDecoder )( 
            IWinMLTokenizer * This,
            /* [retval][out] */ IWinMLTokenizerDecoder **decoder);
        
        END_INTERFACE
    } IWinMLTokenizerVtbl;

    interface IWinMLTokenizer
    {
        CONST_VTBL struct IWinMLTokenizerVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTokenizer_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTokenizer_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTokenizer_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTokenizer_Encode(This,text,flags,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> Encode(This,text,flags,tokenCount,tokenIds) ) 

#define IWinMLTokenizer_Decode(This,tokenIds,tokenCount,flags,text)	\
    ( (This)->lpVtbl -> Decode(This,tokenIds,tokenCount,flags,text) ) 

#define IWinMLTokenizer_CreateDecoder(This,decoder)	\
    ( (This)->lpVtbl -> CreateDecoder(This,decoder) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTokenizer_INTERFACE_DEFINED__ */


#ifndef __IWinMLTokenizerDecoder_INTERFACE_DEFINED__
#define __IWinMLTokenizerDecoder_INTERFACE_DEFINED__

/* interface IWinMLTokenizerDecoder */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTokenizerDecoder;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("d9479bde-aca5-4d03-83e2-03eee893bb7d")
    IWinMLTokenizerDecoder : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE DecodeToken( 
            /* [in] */ UINT32 tokenId,
            /* [string][out] */ LPCWSTR *text) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Reset( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTokenizerDecoderVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTokenizerDecoder * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTokenizerDecoder * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTokenizerDecoder * This);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerDecoder, DecodeToken)
        HRESULT ( STDMETHODCALLTYPE *DecodeToken )( 
            IWinMLTokenizerDecoder * This,
            /* [in] */ UINT32 tokenId,
            /* [string][out] */ LPCWSTR *text);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerDecoder, Reset)
        HRESULT ( STDMETHODCALLTYPE *Reset )( 
            IWinMLTokenizerDecoder * This);
        
        END_INTERFACE
    } IWinMLTokenizerDecoderVtbl;

    interface IWinMLTokenizerDecoder
    {
        CONST_VTBL struct IWinMLTokenizerDecoderVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTokenizerDecoder_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTokenizerDecoder_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTokenizerDecoder_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTokenizerDecoder_DecodeToken(This,tokenId,text)	\
    ( (This)->lpVtbl -> DecodeToken(This,tokenId,text) ) 

#define IWinMLTokenizerDecoder_Reset(This)	\
    ( (This)->lpVtbl -> Reset(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTokenizerDecoder_INTERFACE_DEFINED__ */


#ifndef __IWinMLConversationFormatter_INTERFACE_DEFINED__
#define __IWinMLConversationFormatter_INTERFACE_DEFINED__

/* interface IWinMLConversationFormatter */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLConversationFormatter;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("6211d90c-d780-4990-9e31-befe014b8850")
    IWinMLConversationFormatter : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE EncodeConversation( 
            /* [in] */ UINT32 messageCount,
            /* [size_is][in] */ const WINML_CHAT_MESSAGE *messages,
            /* [in] */ BOOL addGenerationPrompt,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLConversationFormatterVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLConversationFormatter * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLConversationFormatter * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLConversationFormatter * This);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatter, EncodeConversation)
        HRESULT ( STDMETHODCALLTYPE *EncodeConversation )( 
            IWinMLConversationFormatter * This,
            /* [in] */ UINT32 messageCount,
            /* [size_is][in] */ const WINML_CHAT_MESSAGE *messages,
            /* [in] */ BOOL addGenerationPrompt,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        END_INTERFACE
    } IWinMLConversationFormatterVtbl;

    interface IWinMLConversationFormatter
    {
        CONST_VTBL struct IWinMLConversationFormatterVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLConversationFormatter_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLConversationFormatter_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLConversationFormatter_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLConversationFormatter_EncodeConversation(This,messageCount,messages,addGenerationPrompt,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> EncodeConversation(This,messageCount,messages,addGenerationPrompt,tokenCount,tokenIds) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLConversationFormatter_INTERFACE_DEFINED__ */


#ifndef __IWinMLTokenizerMetadata_INTERFACE_DEFINED__
#define __IWinMLTokenizerMetadata_INTERFACE_DEFINED__

/* interface IWinMLTokenizerMetadata */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTokenizerMetadata;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("c3987705-286b-4396-b0a0-49640385dd91")
    IWinMLTokenizerMetadata : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetBosTokenId( 
            /* [out] */ UINT32 *tokenId) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetEosTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE FindTokenId( 
            /* [string][in] */ LPCWSTR token,
            /* [out] */ UINT32 *tokenId) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTokenizerMetadataVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTokenizerMetadata * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTokenizerMetadata * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTokenizerMetadata * This);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerMetadata, GetBosTokenId)
        HRESULT ( STDMETHODCALLTYPE *GetBosTokenId )( 
            IWinMLTokenizerMetadata * This,
            /* [out] */ UINT32 *tokenId);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerMetadata, GetEosTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetEosTokenIds )( 
            IWinMLTokenizerMetadata * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerMetadata, FindTokenId)
        HRESULT ( STDMETHODCALLTYPE *FindTokenId )( 
            IWinMLTokenizerMetadata * This,
            /* [string][in] */ LPCWSTR token,
            /* [out] */ UINT32 *tokenId);
        
        END_INTERFACE
    } IWinMLTokenizerMetadataVtbl;

    interface IWinMLTokenizerMetadata
    {
        CONST_VTBL struct IWinMLTokenizerMetadataVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTokenizerMetadata_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTokenizerMetadata_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTokenizerMetadata_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTokenizerMetadata_GetBosTokenId(This,tokenId)	\
    ( (This)->lpVtbl -> GetBosTokenId(This,tokenId) ) 

#define IWinMLTokenizerMetadata_GetEosTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetEosTokenIds(This,tokenCount,tokenIds) ) 

#define IWinMLTokenizerMetadata_FindTokenId(This,token,tokenId)	\
    ( (This)->lpVtbl -> FindTokenId(This,token,tokenId) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTokenizerMetadata_INTERFACE_DEFINED__ */


/* interface __MIDL_itf_WinMLTokenizer_0000_0004 */
/* [local] */ 

// Create a tokenizer from a tokenizer configuration file.
STDAPI WinMLCreateTokenizerFromFile(
    _In_z_ LPCWSTR configFilePath,
    _COM_Outptr_ IWinMLTokenizer** tokenizer
    );


extern RPC_IF_HANDLE __MIDL_itf_WinMLTokenizer_0000_0004_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLTokenizer_0000_0004_v0_0_s_ifspec;

/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


