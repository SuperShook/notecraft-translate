

/* this ALWAYS GENERATED file contains the definitions for the interfaces */


 /* File created by MIDL compiler version 8.01.0628 */
/* at Tue Jan 19 03:14:07 2038
 */
/* Compiler settings for idl\WinMLConversation.idl:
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

#ifndef __WinMLConversation_h__
#define __WinMLConversation_h__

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

#ifndef __IWinMLStructuredConversationFormatter_FWD_DEFINED__
#define __IWinMLStructuredConversationFormatter_FWD_DEFINED__
typedef interface IWinMLStructuredConversationFormatter IWinMLStructuredConversationFormatter;

#endif 	/* __IWinMLStructuredConversationFormatter_FWD_DEFINED__ */


#ifndef __IWinMLConversationFormatResult_FWD_DEFINED__
#define __IWinMLConversationFormatResult_FWD_DEFINED__
typedef interface IWinMLConversationFormatResult IWinMLConversationFormatResult;

#endif 	/* __IWinMLConversationFormatResult_FWD_DEFINED__ */


#ifndef __IWinMLConversationFormatResultTokenizerIdentity_FWD_DEFINED__
#define __IWinMLConversationFormatResultTokenizerIdentity_FWD_DEFINED__
typedef interface IWinMLConversationFormatResultTokenizerIdentity IWinMLConversationFormatResultTokenizerIdentity;

#endif 	/* __IWinMLConversationFormatResultTokenizerIdentity_FWD_DEFINED__ */


#ifndef __IWinMLTokenizerConstraintFactory_FWD_DEFINED__
#define __IWinMLTokenizerConstraintFactory_FWD_DEFINED__
typedef interface IWinMLTokenizerConstraintFactory IWinMLTokenizerConstraintFactory;

#endif 	/* __IWinMLTokenizerConstraintFactory_FWD_DEFINED__ */


#ifndef __IWinMLTokenConstraint_FWD_DEFINED__
#define __IWinMLTokenConstraint_FWD_DEFINED__
typedef interface IWinMLTokenConstraint IWinMLTokenConstraint;

#endif 	/* __IWinMLTokenConstraint_FWD_DEFINED__ */


#ifndef __IWinMLTokenConstraintGreedySelector_FWD_DEFINED__
#define __IWinMLTokenConstraintGreedySelector_FWD_DEFINED__
typedef interface IWinMLTokenConstraintGreedySelector IWinMLTokenConstraintGreedySelector;

#endif 	/* __IWinMLTokenConstraintGreedySelector_FWD_DEFINED__ */


#ifndef __IWinMLConversationOutputParser_FWD_DEFINED__
#define __IWinMLConversationOutputParser_FWD_DEFINED__
typedef interface IWinMLConversationOutputParser IWinMLConversationOutputParser;

#endif 	/* __IWinMLConversationOutputParser_FWD_DEFINED__ */


#ifndef __IWinMLConversationOutputEvent_FWD_DEFINED__
#define __IWinMLConversationOutputEvent_FWD_DEFINED__
typedef interface IWinMLConversationOutputEvent IWinMLConversationOutputEvent;

#endif 	/* __IWinMLConversationOutputEvent_FWD_DEFINED__ */


/* header files for imported files */
#include "unknwn.h"
#include "WinMLTokenizer.h"

#ifdef __cplusplus
extern "C"{
#endif 


/* interface __MIDL_itf_WinMLConversation_0000_0000 */
/* [local] */ 

#include <WinMLTokenizer.h>








typedef 
enum WINML_CONVERSATION_FORMATTER_MODE
    {
        WINML_CONVERSATION_FORMATTER_MODE_MODEL_DEFAULT	= 0,
        WINML_CONVERSATION_FORMATTER_MODE_PORTABLE_JINJA_V1	= 1,
        WINML_CONVERSATION_FORMATTER_MODE_LEGACY_TEMPLATE_V1	= 2
    } 	WINML_CONVERSATION_FORMATTER_MODE;

typedef 
enum WINML_CONVERSATION_TOOL_CHOICE
    {
        WINML_CONVERSATION_TOOL_CHOICE_AUTO	= 0,
        WINML_CONVERSATION_TOOL_CHOICE_NONE	= 1,
        WINML_CONVERSATION_TOOL_CHOICE_REQUIRED	= 2,
        WINML_CONVERSATION_TOOL_CHOICE_NAMED	= 3
    } 	WINML_CONVERSATION_TOOL_CHOICE;

typedef 
enum WINML_CONVERSATION_PARALLEL_TOOL_CALLS
    {
        WINML_CONVERSATION_PARALLEL_TOOL_CALLS_MODEL_DEFAULT	= 0,
        WINML_CONVERSATION_PARALLEL_TOOL_CALLS_DISABLED	= 1,
        WINML_CONVERSATION_PARALLEL_TOOL_CALLS_ENABLED	= 2
    } 	WINML_CONVERSATION_PARALLEL_TOOL_CALLS;

typedef 
enum WINML_CONVERSATION_CONTINUATION
    {
        WINML_CONVERSATION_CONTINUATION_NONE	= 0,
        WINML_CONVERSATION_CONTINUATION_AUTO	= 1,
        WINML_CONVERSATION_CONTINUATION_CONTENT	= 2,
        WINML_CONVERSATION_CONTINUATION_REASONING	= 3
    } 	WINML_CONVERSATION_CONTINUATION;

typedef 
enum WINML_CONVERSATION_TEMPLATE_VALUE_TYPE
    {
        WINML_CONVERSATION_TEMPLATE_VALUE_TYPE_BOOLEAN	= 0,
        WINML_CONVERSATION_TEMPLATE_VALUE_TYPE_INTEGER	= 1,
        WINML_CONVERSATION_TEMPLATE_VALUE_TYPE_DOUBLE	= 2,
        WINML_CONVERSATION_TEMPLATE_VALUE_TYPE_STRING	= 3,
        WINML_CONVERSATION_TEMPLATE_VALUE_TYPE_JSON	= 4
    } 	WINML_CONVERSATION_TEMPLATE_VALUE_TYPE;

typedef 
enum WINML_CONVERSATION_ENABLE_THINKING
    {
        WINML_CONVERSATION_ENABLE_THINKING_MODEL_DEFAULT	= 0,
        WINML_CONVERSATION_ENABLE_THINKING_DISABLED	= 1,
        WINML_CONVERSATION_ENABLE_THINKING_ENABLED	= 2
    } 	WINML_CONVERSATION_ENABLE_THINKING;

typedef 
enum WINML_CONVERSATION_RESPONSE_FORMAT
    {
        WINML_CONVERSATION_RESPONSE_FORMAT_TEXT	= 0,
        WINML_CONVERSATION_RESPONSE_FORMAT_JSON_OBJECT	= 1,
        WINML_CONVERSATION_RESPONSE_FORMAT_JSON_SCHEMA	= 2
    } 	WINML_CONVERSATION_RESPONSE_FORMAT;

typedef 
enum WINML_CONVERSATION_PARSER_CAPABILITIES
    {
        WINML_CONVERSATION_PARSER_CAPABILITY_NONE	= 0,
        WINML_CONVERSATION_PARSER_CAPABILITY_CONTENT	= 0x1,
        WINML_CONVERSATION_PARSER_CAPABILITY_REASONING	= 0x2,
        WINML_CONVERSATION_PARSER_CAPABILITY_TOOL_CALLS	= 0x4,
        WINML_CONVERSATION_PARSER_CAPABILITY_PARALLEL_TOOL_CALLS	= 0x8
    } 	WINML_CONVERSATION_PARSER_CAPABILITIES;

DEFINE_ENUM_FLAG_OPERATORS(WINML_CONVERSATION_PARSER_CAPABILITIES);
typedef 
enum WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE
    {
        WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE_TOKEN	= 0,
        WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE_TEXT	= 1,
        WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE_PATTERN	= 2,
        WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE_FULL_PATTERN	= 3
    } 	WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE;

typedef 
enum WINML_CONVERSATION_CONSTRAINT_PRESENCE
    {
        WINML_CONVERSATION_CONSTRAINT_PRESENCE_NONE	= 0,
        WINML_CONVERSATION_CONSTRAINT_PRESENCE_PRESENT	= 1
    } 	WINML_CONVERSATION_CONSTRAINT_PRESENCE;

typedef 
enum WINML_CONVERSATION_OUTPUT_EVENT_TYPE
    {
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_CONTENT_DELTA	= 0,
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_REASONING_DELTA	= 1,
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_TOOL_CALL_START	= 2,
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_TOOL_ARGUMENTS_DELTA	= 3,
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_TOOL_CALL_END	= 4,
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_COMPLETED	= 5,
        WINML_CONVERSATION_OUTPUT_EVENT_TYPE_ERROR	= 6
    } 	WINML_CONVERSATION_OUTPUT_EVENT_TYPE;

typedef 
enum WINML_CONVERSATION_OUTPUT_READ_STATUS
    {
        WINML_CONVERSATION_OUTPUT_READ_STATUS_EVENT	= 0,
        WINML_CONVERSATION_OUTPUT_READ_STATUS_EMPTY	= 1
    } 	WINML_CONVERSATION_OUTPUT_READ_STATUS;

typedef 
enum WINML_TOKEN_CONSTRAINT_STATUS
    {
        WINML_TOKEN_CONSTRAINT_STATUS_ACTIVE	= 0,
        WINML_TOKEN_CONSTRAINT_STATUS_COMPLETED	= 1,
        WINML_TOKEN_CONSTRAINT_STATUS_POISONED	= 2
    } 	WINML_TOKEN_CONSTRAINT_STATUS;

typedef 
enum WINML_TOKEN_CONSTRAINT_STATE_FLAGS
    {
        WINML_TOKEN_CONSTRAINT_STATE_FLAG_NONE	= 0,
        WINML_TOKEN_CONSTRAINT_STATE_FLAG_AWAITING_TRIGGER	= 0x1,
        WINML_TOKEN_CONSTRAINT_STATE_FLAG_CAN_STOP	= 0x2
    } 	WINML_TOKEN_CONSTRAINT_STATE_FLAGS;

DEFINE_ENUM_FLAG_OPERATORS(WINML_TOKEN_CONSTRAINT_STATE_FLAGS);
typedef struct WINML_CONSTRAINT_VOCABULARY_IDENTITY
    {
    UINT32 tokenCount;
    BYTE sha256[ 32 ];
    } 	WINML_CONSTRAINT_VOCABULARY_IDENTITY;

typedef struct WINML_TOKEN_CONSTRAINT_CANDIDATE
    {
    UINT32 tokenId;
    FLOAT logit;
    } 	WINML_TOKEN_CONSTRAINT_CANDIDATE;

typedef struct WINML_TOKEN_CONSTRAINT_CANDIDATE_BUFFER
    {
    UINT32 candidateCount;
    UINT32 candidateCapacity;
    /* [size_is][unique] */ WINML_TOKEN_CONSTRAINT_CANDIDATE *candidates;
    } 	WINML_TOKEN_CONSTRAINT_CANDIDATE_BUFFER;

typedef struct WINML_TOKEN_CONSTRAINT_STATE
    {
    WINML_TOKEN_CONSTRAINT_STATUS status;
    WINML_TOKEN_CONSTRAINT_STATE_FLAGS stateFlags;
    UINT64 acceptedTokenCount;
    UINT32 peakStackCount;
    UINT32 peakStackDepth;
    } 	WINML_TOKEN_CONSTRAINT_STATE;

typedef struct WINML_CONVERSATION_TOOL_CALL
    {
    /* [string] */ LPCWSTR id;
    /* [string] */ LPCWSTR name;
    /* [string] */ LPCWSTR argumentsJson;
    /* [string][unique] */ LPCWSTR modelNativeId;
    /* [string][unique] */ LPCWSTR extensionsJson;
    } 	WINML_CONVERSATION_TOOL_CALL;

typedef struct WINML_CONVERSATION_CONTENT_PART
    {
    /* [string] */ LPCWSTR type;
    /* [string][unique] */ LPCWSTR text;
    /* [string][unique] */ LPCWSTR jsonValue;
    /* [string][unique] */ LPCWSTR modelNativeId;
    /* [string][unique] */ LPCWSTR extensionsJson;
    } 	WINML_CONVERSATION_CONTENT_PART;

typedef struct WINML_CONVERSATION_MESSAGE
    {
    /* [string] */ LPCWSTR role;
    /* [string][unique] */ LPCWSTR content;
    /* [string][unique] */ LPCWSTR reasoningContent;
    UINT32 toolCallCount;
    /* [size_is][unique] */ const WINML_CONVERSATION_TOOL_CALL *toolCalls;
    /* [string][unique] */ LPCWSTR toolCallId;
    /* [string][unique] */ LPCWSTR toolName;
    UINT32 contentPartCount;
    /* [size_is][unique] */ const WINML_CONVERSATION_CONTENT_PART *contentParts;
    /* [string][unique] */ LPCWSTR modelNativeId;
    /* [string][unique] */ LPCWSTR extensionsJson;
    } 	WINML_CONVERSATION_MESSAGE;

typedef struct WINML_CONVERSATION_TOOL
    {
    /* [string] */ LPCWSTR name;
    /* [string][unique] */ LPCWSTR description;
    /* [string] */ LPCWSTR parametersJson;
    /* [string][unique] */ LPCWSTR type;
    /* [string][unique] */ LPCWSTR modelNativeId;
    /* [string][unique] */ LPCWSTR extensionsJson;
    } 	WINML_CONVERSATION_TOOL;

typedef struct WINML_CONVERSATION_TEMPLATE_VALUE
    {
    /* [string] */ LPCWSTR name;
    WINML_CONVERSATION_TEMPLATE_VALUE_TYPE type;
    BOOL booleanValue;
    INT64 integerValue;
    DOUBLE doubleValue;
    /* [string][unique] */ LPCWSTR stringValue;
    /* [string][unique] */ LPCWSTR jsonValue;
    } 	WINML_CONVERSATION_TEMPLATE_VALUE;

typedef struct WINML_CONVERSATION_REQUEST
    {
    WINML_CONVERSATION_FORMATTER_MODE formatterMode;
    UINT32 messageCount;
    /* [size_is][unique] */ const WINML_CONVERSATION_MESSAGE *messages;
    UINT32 toolCount;
    /* [size_is][unique] */ const WINML_CONVERSATION_TOOL *tools;
    WINML_CONVERSATION_TOOL_CHOICE toolChoice;
    /* [string][unique] */ LPCWSTR namedToolChoice;
    WINML_CONVERSATION_PARALLEL_TOOL_CALLS parallelToolCalls;
    BOOL addGenerationPrompt;
    WINML_CONVERSATION_CONTINUATION continuation;
    WINML_CONVERSATION_RESPONSE_FORMAT responseFormat;
    /* [string][unique] */ LPCWSTR responseSchemaName;
    /* [string][unique] */ LPCWSTR responseSchemaDescription;
    /* [string][unique] */ LPCWSTR responseSchemaJson;
    BOOL responseSchemaStrict;
    UINT32 templateValueCount;
    /* [size_is][unique] */ const WINML_CONVERSATION_TEMPLATE_VALUE *templateValues;
    BOOL hasTimestamp;
    INT64 timestampUnixSeconds;
    BOOL hasTimeZoneOffset;
    INT32 timeZoneOffsetMinutes;
    WINML_CONVERSATION_ENABLE_THINKING enableThinking;
    /* [string][unique] */ LPCWSTR extensionsJson;
    } 	WINML_CONVERSATION_REQUEST;



extern RPC_IF_HANDLE __MIDL_itf_WinMLConversation_0000_0000_v0_0_c_ifspec;
extern RPC_IF_HANDLE __MIDL_itf_WinMLConversation_0000_0000_v0_0_s_ifspec;

#ifndef __IWinMLStructuredConversationFormatter_INTERFACE_DEFINED__
#define __IWinMLStructuredConversationFormatter_INTERFACE_DEFINED__

/* interface IWinMLStructuredConversationFormatter */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLStructuredConversationFormatter;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("83625e5f-1f96-4a7e-beb2-57ec481474cc")
    IWinMLStructuredConversationFormatter : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE FormatConversation( 
            /* [in] */ const WINML_CONVERSATION_REQUEST *request,
            /* [retval][out] */ IWinMLConversationFormatResult **result) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLStructuredConversationFormatterVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLStructuredConversationFormatter * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLStructuredConversationFormatter * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLStructuredConversationFormatter * This);
        
        DECLSPEC_XFGVIRT(IWinMLStructuredConversationFormatter, FormatConversation)
        HRESULT ( STDMETHODCALLTYPE *FormatConversation )( 
            IWinMLStructuredConversationFormatter * This,
            /* [in] */ const WINML_CONVERSATION_REQUEST *request,
            /* [retval][out] */ IWinMLConversationFormatResult **result);
        
        END_INTERFACE
    } IWinMLStructuredConversationFormatterVtbl;

    interface IWinMLStructuredConversationFormatter
    {
        CONST_VTBL struct IWinMLStructuredConversationFormatterVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLStructuredConversationFormatter_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLStructuredConversationFormatter_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLStructuredConversationFormatter_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLStructuredConversationFormatter_FormatConversation(This,request,result)	\
    ( (This)->lpVtbl -> FormatConversation(This,request,result) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLStructuredConversationFormatter_INTERFACE_DEFINED__ */


#ifndef __IWinMLConversationFormatResult_INTERFACE_DEFINED__
#define __IWinMLConversationFormatResult_INTERFACE_DEFINED__

/* interface IWinMLConversationFormatResult */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLConversationFormatResult;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("e91e07c1-f82c-4474-902a-f025838ab01e")
    IWinMLConversationFormatResult : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetTokenIds( 
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetImplementationIdentity( 
            /* [string][out] */ LPCWSTR *identity,
            /* [out] */ UINT32 *version) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetGenerationPrompt( 
            /* [string][out] */ LPCWSTR *generationPrompt) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetGenerationPromptMetadata( 
            /* [out] */ BOOL *generationPromptAdded,
            /* [out] */ WINML_CONVERSATION_CONTINUATION *continuation) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetAdditionalStopCount( 
            /* [out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetAdditionalStop( 
            /* [in] */ UINT32 index,
            /* [string][out] */ LPCWSTR *stop) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetParserCapabilities( 
            /* [out] */ WINML_CONVERSATION_PARSER_CAPABILITIES *capabilities) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetConstraint( 
            /* [out] */ WINML_CONVERSATION_CONSTRAINT_PRESENCE *presence,
            /* [string][out] */ LPCWSTR *syntax,
            /* [out] */ UINT32 *syntaxVersion,
            /* [out] */ BOOL *lazy,
            /* [string][out] */ LPCWSTR *value) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetConstraintTriggerCount( 
            /* [out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetConstraintTrigger( 
            /* [in] */ UINT32 index,
            /* [out] */ WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE *type,
            /* [out] */ BOOL *hasTokenId,
            /* [out] */ UINT32 *tokenId,
            /* [string][out] */ LPCWSTR *value) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPreservedTokenCount( 
            /* [out] */ UINT32 *count) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetPreservedToken( 
            /* [in] */ UINT32 index,
            /* [out] */ BOOL *hasTokenId,
            /* [out] */ UINT32 *tokenId,
            /* [string][out] */ LPCWSTR *text) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateOutputParser( 
            /* [retval][out] */ IWinMLConversationOutputParser **parser) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLConversationFormatResultVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLConversationFormatResult * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLConversationFormatResult * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLConversationFormatResult * This);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetTokenIds)
        HRESULT ( STDMETHODCALLTYPE *GetTokenIds )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ UINT32 *tokenCount,
            /* [size_is][size_is][out] */ UINT32 **tokenIds);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetImplementationIdentity)
        HRESULT ( STDMETHODCALLTYPE *GetImplementationIdentity )( 
            IWinMLConversationFormatResult * This,
            /* [string][out] */ LPCWSTR *identity,
            /* [out] */ UINT32 *version);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetGenerationPrompt)
        HRESULT ( STDMETHODCALLTYPE *GetGenerationPrompt )( 
            IWinMLConversationFormatResult * This,
            /* [string][out] */ LPCWSTR *generationPrompt);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetGenerationPromptMetadata)
        HRESULT ( STDMETHODCALLTYPE *GetGenerationPromptMetadata )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ BOOL *generationPromptAdded,
            /* [out] */ WINML_CONVERSATION_CONTINUATION *continuation);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetAdditionalStopCount)
        HRESULT ( STDMETHODCALLTYPE *GetAdditionalStopCount )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetAdditionalStop)
        HRESULT ( STDMETHODCALLTYPE *GetAdditionalStop )( 
            IWinMLConversationFormatResult * This,
            /* [in] */ UINT32 index,
            /* [string][out] */ LPCWSTR *stop);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetParserCapabilities)
        HRESULT ( STDMETHODCALLTYPE *GetParserCapabilities )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ WINML_CONVERSATION_PARSER_CAPABILITIES *capabilities);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetConstraint)
        HRESULT ( STDMETHODCALLTYPE *GetConstraint )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ WINML_CONVERSATION_CONSTRAINT_PRESENCE *presence,
            /* [string][out] */ LPCWSTR *syntax,
            /* [out] */ UINT32 *syntaxVersion,
            /* [out] */ BOOL *lazy,
            /* [string][out] */ LPCWSTR *value);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetConstraintTriggerCount)
        HRESULT ( STDMETHODCALLTYPE *GetConstraintTriggerCount )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetConstraintTrigger)
        HRESULT ( STDMETHODCALLTYPE *GetConstraintTrigger )( 
            IWinMLConversationFormatResult * This,
            /* [in] */ UINT32 index,
            /* [out] */ WINML_CONVERSATION_CONSTRAINT_TRIGGER_TYPE *type,
            /* [out] */ BOOL *hasTokenId,
            /* [out] */ UINT32 *tokenId,
            /* [string][out] */ LPCWSTR *value);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetPreservedTokenCount)
        HRESULT ( STDMETHODCALLTYPE *GetPreservedTokenCount )( 
            IWinMLConversationFormatResult * This,
            /* [out] */ UINT32 *count);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, GetPreservedToken)
        HRESULT ( STDMETHODCALLTYPE *GetPreservedToken )( 
            IWinMLConversationFormatResult * This,
            /* [in] */ UINT32 index,
            /* [out] */ BOOL *hasTokenId,
            /* [out] */ UINT32 *tokenId,
            /* [string][out] */ LPCWSTR *text);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResult, CreateOutputParser)
        HRESULT ( STDMETHODCALLTYPE *CreateOutputParser )( 
            IWinMLConversationFormatResult * This,
            /* [retval][out] */ IWinMLConversationOutputParser **parser);
        
        END_INTERFACE
    } IWinMLConversationFormatResultVtbl;

    interface IWinMLConversationFormatResult
    {
        CONST_VTBL struct IWinMLConversationFormatResultVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLConversationFormatResult_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLConversationFormatResult_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLConversationFormatResult_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLConversationFormatResult_GetTokenIds(This,tokenCount,tokenIds)	\
    ( (This)->lpVtbl -> GetTokenIds(This,tokenCount,tokenIds) ) 

#define IWinMLConversationFormatResult_GetImplementationIdentity(This,identity,version)	\
    ( (This)->lpVtbl -> GetImplementationIdentity(This,identity,version) ) 

#define IWinMLConversationFormatResult_GetGenerationPrompt(This,generationPrompt)	\
    ( (This)->lpVtbl -> GetGenerationPrompt(This,generationPrompt) ) 

#define IWinMLConversationFormatResult_GetGenerationPromptMetadata(This,generationPromptAdded,continuation)	\
    ( (This)->lpVtbl -> GetGenerationPromptMetadata(This,generationPromptAdded,continuation) ) 

#define IWinMLConversationFormatResult_GetAdditionalStopCount(This,count)	\
    ( (This)->lpVtbl -> GetAdditionalStopCount(This,count) ) 

#define IWinMLConversationFormatResult_GetAdditionalStop(This,index,stop)	\
    ( (This)->lpVtbl -> GetAdditionalStop(This,index,stop) ) 

#define IWinMLConversationFormatResult_GetParserCapabilities(This,capabilities)	\
    ( (This)->lpVtbl -> GetParserCapabilities(This,capabilities) ) 

#define IWinMLConversationFormatResult_GetConstraint(This,presence,syntax,syntaxVersion,lazy,value)	\
    ( (This)->lpVtbl -> GetConstraint(This,presence,syntax,syntaxVersion,lazy,value) ) 

#define IWinMLConversationFormatResult_GetConstraintTriggerCount(This,count)	\
    ( (This)->lpVtbl -> GetConstraintTriggerCount(This,count) ) 

#define IWinMLConversationFormatResult_GetConstraintTrigger(This,index,type,hasTokenId,tokenId,value)	\
    ( (This)->lpVtbl -> GetConstraintTrigger(This,index,type,hasTokenId,tokenId,value) ) 

#define IWinMLConversationFormatResult_GetPreservedTokenCount(This,count)	\
    ( (This)->lpVtbl -> GetPreservedTokenCount(This,count) ) 

#define IWinMLConversationFormatResult_GetPreservedToken(This,index,hasTokenId,tokenId,text)	\
    ( (This)->lpVtbl -> GetPreservedToken(This,index,hasTokenId,tokenId,text) ) 

#define IWinMLConversationFormatResult_CreateOutputParser(This,parser)	\
    ( (This)->lpVtbl -> CreateOutputParser(This,parser) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLConversationFormatResult_INTERFACE_DEFINED__ */


#ifndef __IWinMLConversationFormatResultTokenizerIdentity_INTERFACE_DEFINED__
#define __IWinMLConversationFormatResultTokenizerIdentity_INTERFACE_DEFINED__

/* interface IWinMLConversationFormatResultTokenizerIdentity */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLConversationFormatResultTokenizerIdentity;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("81bf9afd-abf2-417b-9c89-9d7ddc26719a")
    IWinMLConversationFormatResultTokenizerIdentity : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetTokenizer( 
            /* [retval][out] */ IWinMLTokenizer **tokenizer) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLConversationFormatResultTokenizerIdentityVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLConversationFormatResultTokenizerIdentity * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLConversationFormatResultTokenizerIdentity * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLConversationFormatResultTokenizerIdentity * This);
        
        DECLSPEC_XFGVIRT(IWinMLConversationFormatResultTokenizerIdentity, GetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *GetTokenizer )( 
            IWinMLConversationFormatResultTokenizerIdentity * This,
            /* [retval][out] */ IWinMLTokenizer **tokenizer);
        
        END_INTERFACE
    } IWinMLConversationFormatResultTokenizerIdentityVtbl;

    interface IWinMLConversationFormatResultTokenizerIdentity
    {
        CONST_VTBL struct IWinMLConversationFormatResultTokenizerIdentityVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLConversationFormatResultTokenizerIdentity_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLConversationFormatResultTokenizerIdentity_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLConversationFormatResultTokenizerIdentity_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLConversationFormatResultTokenizerIdentity_GetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> GetTokenizer(This,tokenizer) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLConversationFormatResultTokenizerIdentity_INTERFACE_DEFINED__ */


#ifndef __IWinMLTokenizerConstraintFactory_INTERFACE_DEFINED__
#define __IWinMLTokenizerConstraintFactory_INTERFACE_DEFINED__

/* interface IWinMLTokenizerConstraintFactory */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTokenizerConstraintFactory;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("843bd8ba-1797-4f47-917a-320bd1fb4ddc")
    IWinMLTokenizerConstraintFactory : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetVocabularyIdentity( 
            /* [out] */ WINML_CONSTRAINT_VOCABULARY_IDENTITY *identity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetTokenizer( 
            /* [retval][out] */ IWinMLTokenizer **tokenizer) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE CreateConstraint( 
            /* [in] */ IWinMLConversationFormatResult *formatResult,
            /* [retval][out] */ IWinMLTokenConstraint **constraint) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTokenizerConstraintFactoryVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTokenizerConstraintFactory * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTokenizerConstraintFactory * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTokenizerConstraintFactory * This);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerConstraintFactory, GetVocabularyIdentity)
        HRESULT ( STDMETHODCALLTYPE *GetVocabularyIdentity )( 
            IWinMLTokenizerConstraintFactory * This,
            /* [out] */ WINML_CONSTRAINT_VOCABULARY_IDENTITY *identity);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerConstraintFactory, GetTokenizer)
        HRESULT ( STDMETHODCALLTYPE *GetTokenizer )( 
            IWinMLTokenizerConstraintFactory * This,
            /* [retval][out] */ IWinMLTokenizer **tokenizer);
        
        DECLSPEC_XFGVIRT(IWinMLTokenizerConstraintFactory, CreateConstraint)
        HRESULT ( STDMETHODCALLTYPE *CreateConstraint )( 
            IWinMLTokenizerConstraintFactory * This,
            /* [in] */ IWinMLConversationFormatResult *formatResult,
            /* [retval][out] */ IWinMLTokenConstraint **constraint);
        
        END_INTERFACE
    } IWinMLTokenizerConstraintFactoryVtbl;

    interface IWinMLTokenizerConstraintFactory
    {
        CONST_VTBL struct IWinMLTokenizerConstraintFactoryVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTokenizerConstraintFactory_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTokenizerConstraintFactory_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTokenizerConstraintFactory_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTokenizerConstraintFactory_GetVocabularyIdentity(This,identity)	\
    ( (This)->lpVtbl -> GetVocabularyIdentity(This,identity) ) 

#define IWinMLTokenizerConstraintFactory_GetTokenizer(This,tokenizer)	\
    ( (This)->lpVtbl -> GetTokenizer(This,tokenizer) ) 

#define IWinMLTokenizerConstraintFactory_CreateConstraint(This,formatResult,constraint)	\
    ( (This)->lpVtbl -> CreateConstraint(This,formatResult,constraint) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTokenizerConstraintFactory_INTERFACE_DEFINED__ */


#ifndef __IWinMLTokenConstraint_INTERFACE_DEFINED__
#define __IWinMLTokenConstraint_INTERFACE_DEFINED__

/* interface IWinMLTokenConstraint */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTokenConstraint;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("4fff037c-1d7f-40df-9026-b6ed7c71c395")
    IWinMLTokenConstraint : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetVocabularyIdentity( 
            /* [out] */ WINML_CONSTRAINT_VOCABULARY_IDENTITY *identity) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE FilterCandidates( 
            /* [out][in] */ WINML_TOKEN_CONSTRAINT_CANDIDATE_BUFFER *candidates) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE AcceptToken( 
            /* [in] */ UINT32 tokenId) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE IsStopToken( 
            /* [in] */ UINT32 tokenId,
            /* [out] */ BOOL *isStopToken) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE IsPreservedToken( 
            /* [in] */ UINT32 tokenId,
            /* [out] */ BOOL *isPreservedToken) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetState( 
            /* [out] */ WINML_TOKEN_CONSTRAINT_STATE *state) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Reset( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTokenConstraintVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTokenConstraint * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTokenConstraint * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTokenConstraint * This);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, GetVocabularyIdentity)
        HRESULT ( STDMETHODCALLTYPE *GetVocabularyIdentity )( 
            IWinMLTokenConstraint * This,
            /* [out] */ WINML_CONSTRAINT_VOCABULARY_IDENTITY *identity);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, FilterCandidates)
        HRESULT ( STDMETHODCALLTYPE *FilterCandidates )( 
            IWinMLTokenConstraint * This,
            /* [out][in] */ WINML_TOKEN_CONSTRAINT_CANDIDATE_BUFFER *candidates);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, AcceptToken)
        HRESULT ( STDMETHODCALLTYPE *AcceptToken )( 
            IWinMLTokenConstraint * This,
            /* [in] */ UINT32 tokenId);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, IsStopToken)
        HRESULT ( STDMETHODCALLTYPE *IsStopToken )( 
            IWinMLTokenConstraint * This,
            /* [in] */ UINT32 tokenId,
            /* [out] */ BOOL *isStopToken);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, IsPreservedToken)
        HRESULT ( STDMETHODCALLTYPE *IsPreservedToken )( 
            IWinMLTokenConstraint * This,
            /* [in] */ UINT32 tokenId,
            /* [out] */ BOOL *isPreservedToken);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, GetState)
        HRESULT ( STDMETHODCALLTYPE *GetState )( 
            IWinMLTokenConstraint * This,
            /* [out] */ WINML_TOKEN_CONSTRAINT_STATE *state);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraint, Reset)
        HRESULT ( STDMETHODCALLTYPE *Reset )( 
            IWinMLTokenConstraint * This);
        
        END_INTERFACE
    } IWinMLTokenConstraintVtbl;

    interface IWinMLTokenConstraint
    {
        CONST_VTBL struct IWinMLTokenConstraintVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTokenConstraint_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTokenConstraint_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTokenConstraint_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTokenConstraint_GetVocabularyIdentity(This,identity)	\
    ( (This)->lpVtbl -> GetVocabularyIdentity(This,identity) ) 

#define IWinMLTokenConstraint_FilterCandidates(This,candidates)	\
    ( (This)->lpVtbl -> FilterCandidates(This,candidates) ) 

#define IWinMLTokenConstraint_AcceptToken(This,tokenId)	\
    ( (This)->lpVtbl -> AcceptToken(This,tokenId) ) 

#define IWinMLTokenConstraint_IsStopToken(This,tokenId,isStopToken)	\
    ( (This)->lpVtbl -> IsStopToken(This,tokenId,isStopToken) ) 

#define IWinMLTokenConstraint_IsPreservedToken(This,tokenId,isPreservedToken)	\
    ( (This)->lpVtbl -> IsPreservedToken(This,tokenId,isPreservedToken) ) 

#define IWinMLTokenConstraint_GetState(This,state)	\
    ( (This)->lpVtbl -> GetState(This,state) ) 

#define IWinMLTokenConstraint_Reset(This)	\
    ( (This)->lpVtbl -> Reset(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTokenConstraint_INTERFACE_DEFINED__ */


#ifndef __IWinMLTokenConstraintGreedySelector_INTERFACE_DEFINED__
#define __IWinMLTokenConstraintGreedySelector_INTERFACE_DEFINED__

/* interface IWinMLTokenConstraintGreedySelector */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLTokenConstraintGreedySelector;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("a0358905-2a3c-42dc-9e0b-5382b90a6ac4")
    IWinMLTokenConstraintGreedySelector : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE SelectHighestAllowedCandidate( 
            /* [in] */ UINT32 candidateCount,
            /* [size_is][in] */ const WINML_TOKEN_CONSTRAINT_CANDIDATE *candidates,
            /* [out] */ UINT32 *selectedTokenId) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLTokenConstraintGreedySelectorVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLTokenConstraintGreedySelector * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLTokenConstraintGreedySelector * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLTokenConstraintGreedySelector * This);
        
        DECLSPEC_XFGVIRT(IWinMLTokenConstraintGreedySelector, SelectHighestAllowedCandidate)
        HRESULT ( STDMETHODCALLTYPE *SelectHighestAllowedCandidate )( 
            IWinMLTokenConstraintGreedySelector * This,
            /* [in] */ UINT32 candidateCount,
            /* [size_is][in] */ const WINML_TOKEN_CONSTRAINT_CANDIDATE *candidates,
            /* [out] */ UINT32 *selectedTokenId);
        
        END_INTERFACE
    } IWinMLTokenConstraintGreedySelectorVtbl;

    interface IWinMLTokenConstraintGreedySelector
    {
        CONST_VTBL struct IWinMLTokenConstraintGreedySelectorVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLTokenConstraintGreedySelector_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLTokenConstraintGreedySelector_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLTokenConstraintGreedySelector_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLTokenConstraintGreedySelector_SelectHighestAllowedCandidate(This,candidateCount,candidates,selectedTokenId)	\
    ( (This)->lpVtbl -> SelectHighestAllowedCandidate(This,candidateCount,candidates,selectedTokenId) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLTokenConstraintGreedySelector_INTERFACE_DEFINED__ */


#ifndef __IWinMLConversationOutputParser_INTERFACE_DEFINED__
#define __IWinMLConversationOutputParser_INTERFACE_DEFINED__

/* interface IWinMLConversationOutputParser */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLConversationOutputParser;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("c1b63305-af7d-49e2-9c24-c58ca98c2503")
    IWinMLConversationOutputParser : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE Append( 
            /* [string][in] */ LPCWSTR text) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Flush( void) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE ReadEvent( 
            /* [out] */ WINML_CONVERSATION_OUTPUT_READ_STATUS *readStatus,
            /* [out] */ IWinMLConversationOutputEvent **event) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE Reset( void) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLConversationOutputParserVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLConversationOutputParser * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLConversationOutputParser * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLConversationOutputParser * This);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputParser, Append)
        HRESULT ( STDMETHODCALLTYPE *Append )( 
            IWinMLConversationOutputParser * This,
            /* [string][in] */ LPCWSTR text);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputParser, Flush)
        HRESULT ( STDMETHODCALLTYPE *Flush )( 
            IWinMLConversationOutputParser * This);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputParser, ReadEvent)
        HRESULT ( STDMETHODCALLTYPE *ReadEvent )( 
            IWinMLConversationOutputParser * This,
            /* [out] */ WINML_CONVERSATION_OUTPUT_READ_STATUS *readStatus,
            /* [out] */ IWinMLConversationOutputEvent **event);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputParser, Reset)
        HRESULT ( STDMETHODCALLTYPE *Reset )( 
            IWinMLConversationOutputParser * This);
        
        END_INTERFACE
    } IWinMLConversationOutputParserVtbl;

    interface IWinMLConversationOutputParser
    {
        CONST_VTBL struct IWinMLConversationOutputParserVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLConversationOutputParser_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLConversationOutputParser_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLConversationOutputParser_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLConversationOutputParser_Append(This,text)	\
    ( (This)->lpVtbl -> Append(This,text) ) 

#define IWinMLConversationOutputParser_Flush(This)	\
    ( (This)->lpVtbl -> Flush(This) ) 

#define IWinMLConversationOutputParser_ReadEvent(This,readStatus,event)	\
    ( (This)->lpVtbl -> ReadEvent(This,readStatus,event) ) 

#define IWinMLConversationOutputParser_Reset(This)	\
    ( (This)->lpVtbl -> Reset(This) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLConversationOutputParser_INTERFACE_DEFINED__ */


#ifndef __IWinMLConversationOutputEvent_INTERFACE_DEFINED__
#define __IWinMLConversationOutputEvent_INTERFACE_DEFINED__

/* interface IWinMLConversationOutputEvent */
/* [unique][uuid][local][object] */ 


EXTERN_C const IID IID_IWinMLConversationOutputEvent;

#if defined(__cplusplus) && !defined(CINTERFACE)
    
    MIDL_INTERFACE("f2826328-b0b7-489b-8c90-2ff83b8f6e15")
    IWinMLConversationOutputEvent : public IUnknown
    {
    public:
        virtual HRESULT STDMETHODCALLTYPE GetType( 
            /* [out] */ WINML_CONVERSATION_OUTPUT_EVENT_TYPE *type) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetToolCallIndex( 
            /* [out] */ UINT32 *index) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetCallId( 
            /* [string][out] */ LPCWSTR *callId) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetToolName( 
            /* [string][out] */ LPCWSTR *toolName) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetText( 
            /* [string][out] */ LPCWSTR *text) = 0;
        
        virtual HRESULT STDMETHODCALLTYPE GetError( 
            /* [out] */ HRESULT *errorCode,
            /* [string][out] */ LPCWSTR *message) = 0;
        
    };
    
    
#else 	/* C style interface */

    typedef struct IWinMLConversationOutputEventVtbl
    {
        BEGIN_INTERFACE
        
        DECLSPEC_XFGVIRT(IUnknown, QueryInterface)
        HRESULT ( STDMETHODCALLTYPE *QueryInterface )( 
            IWinMLConversationOutputEvent * This,
            /* [in] */ REFIID riid,
            /* [annotation][iid_is][out] */ 
            _COM_Outptr_  void **ppvObject);
        
        DECLSPEC_XFGVIRT(IUnknown, AddRef)
        ULONG ( STDMETHODCALLTYPE *AddRef )( 
            IWinMLConversationOutputEvent * This);
        
        DECLSPEC_XFGVIRT(IUnknown, Release)
        ULONG ( STDMETHODCALLTYPE *Release )( 
            IWinMLConversationOutputEvent * This);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputEvent, GetType)
        HRESULT ( STDMETHODCALLTYPE *GetType )( 
            IWinMLConversationOutputEvent * This,
            /* [out] */ WINML_CONVERSATION_OUTPUT_EVENT_TYPE *type);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputEvent, GetToolCallIndex)
        HRESULT ( STDMETHODCALLTYPE *GetToolCallIndex )( 
            IWinMLConversationOutputEvent * This,
            /* [out] */ UINT32 *index);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputEvent, GetCallId)
        HRESULT ( STDMETHODCALLTYPE *GetCallId )( 
            IWinMLConversationOutputEvent * This,
            /* [string][out] */ LPCWSTR *callId);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputEvent, GetToolName)
        HRESULT ( STDMETHODCALLTYPE *GetToolName )( 
            IWinMLConversationOutputEvent * This,
            /* [string][out] */ LPCWSTR *toolName);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputEvent, GetText)
        HRESULT ( STDMETHODCALLTYPE *GetText )( 
            IWinMLConversationOutputEvent * This,
            /* [string][out] */ LPCWSTR *text);
        
        DECLSPEC_XFGVIRT(IWinMLConversationOutputEvent, GetError)
        HRESULT ( STDMETHODCALLTYPE *GetError )( 
            IWinMLConversationOutputEvent * This,
            /* [out] */ HRESULT *errorCode,
            /* [string][out] */ LPCWSTR *message);
        
        END_INTERFACE
    } IWinMLConversationOutputEventVtbl;

    interface IWinMLConversationOutputEvent
    {
        CONST_VTBL struct IWinMLConversationOutputEventVtbl *lpVtbl;
    };

    

#ifdef COBJMACROS


#define IWinMLConversationOutputEvent_QueryInterface(This,riid,ppvObject)	\
    ( (This)->lpVtbl -> QueryInterface(This,riid,ppvObject) ) 

#define IWinMLConversationOutputEvent_AddRef(This)	\
    ( (This)->lpVtbl -> AddRef(This) ) 

#define IWinMLConversationOutputEvent_Release(This)	\
    ( (This)->lpVtbl -> Release(This) ) 


#define IWinMLConversationOutputEvent_GetType(This,type)	\
    ( (This)->lpVtbl -> GetType(This,type) ) 

#define IWinMLConversationOutputEvent_GetToolCallIndex(This,index)	\
    ( (This)->lpVtbl -> GetToolCallIndex(This,index) ) 

#define IWinMLConversationOutputEvent_GetCallId(This,callId)	\
    ( (This)->lpVtbl -> GetCallId(This,callId) ) 

#define IWinMLConversationOutputEvent_GetToolName(This,toolName)	\
    ( (This)->lpVtbl -> GetToolName(This,toolName) ) 

#define IWinMLConversationOutputEvent_GetText(This,text)	\
    ( (This)->lpVtbl -> GetText(This,text) ) 

#define IWinMLConversationOutputEvent_GetError(This,errorCode,message)	\
    ( (This)->lpVtbl -> GetError(This,errorCode,message) ) 

#endif /* COBJMACROS */


#endif 	/* C style interface */




#endif 	/* __IWinMLConversationOutputEvent_INTERFACE_DEFINED__ */


/* Additional Prototypes for ALL interfaces */

/* end of Additional Prototypes */

#ifdef __cplusplus
}
#endif

#endif


