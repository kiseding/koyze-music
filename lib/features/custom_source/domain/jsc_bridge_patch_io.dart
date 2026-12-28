import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/javascript_runtime.dart';
import 'package:flutter_js/javascriptcore/binding/js_object_ref.dart'
    as js_object;
import 'package:flutter_js/javascriptcore/flutter_jscore.dart';
import 'package:flutter_js/javascriptcore/jscore_bindings.dart';
import 'package:flutter_js/javascriptcore/jscore_runtime.dart';

/// flutter_js 的 `JavascriptCoreRuntime` 用单个静态回调 `_sendMessageDartFunc`
/// 接收所有 JSC 实例的 `sendMessage(...)`。只要同时存在或先后创建超过一个
/// 运行时（例如更新音源、跑音源检测、切换源），后创建的实例会覆盖该静态字段；
/// 旧运行时退役移除 `channelFunctionsRegistered` 后，活跃音源发出的
/// `sendMessage` 仍会被路由到被覆盖的实例，直接触发空指针或跨上下文读值错误，
/// 导致听歌失效、必须重启 App。
///
/// 这里在 iOS/macOS 上把每个 `JavascriptCoreRuntime` 的 `globalThis.sendMessage`
/// 替换为按 `JSContextGetGlobalContext(ctx)` 精确分发的桥接函数，彻底隔离多实例。
final Map<int, JavascriptCoreRuntime> _jscRuntimesByGlobalContext = {};

String _readJsString(Pointer ctx, Pointer jsValueRef) {
  if (jSValueIsNull(ctx, jsValueRef) == 1) return 'null';
  if (jSValueIsUndefined(ctx, jsValueRef) == 1) return 'undefined';
  final jsStr = jSValueToStringCopy(ctx, jsValueRef, nullptr);
  if (jsStr == nullptr) return 'null';
  try {
    final chars = jSStringGetCharactersPtr(jsStr);
    final length = jSStringGetLength(jsStr);
    if (chars == nullptr || length <= 0) return '';
    return String.fromCharCodes(
      Uint16List.view(
        chars.cast<Uint16>().asTypedList(length).buffer,
        0,
        length,
      ),
    );
  } finally {
    jSStringRelease(jsStr);
  }
}

Pointer _constructPromiseFor(
  JavascriptCoreRuntime runtime,
  Future<dynamic> future,
) {
  final id = identityHashCode(future);
  final script =
      'var __JSC_promise_result$id = {};'
      'new Promise(function(resolve, reject) {'
      '  __JSC_promise_result$id.resolve = resolve;'
      '  __JSC_promise_result$id.reject = reject;'
      '});';
  final scriptCString = script.toNativeUtf8();
  final jsScript = jSStringCreateWithUTF8CString(scriptCString);
  calloc.free(scriptCString);
  late final Pointer jsValueRef;
  try {
    jsValueRef = jSEvaluateScript(
      runtime.context.pointer,
      jsScript,
      nullptr,
      nullptr,
      1,
      nullptr,
    );
  } finally {
    jSStringRelease(jsScript);
  }

  future
      .then((value) {
        final globalAddress = runtime.context.pointer.address;
        if (!identical(_jscRuntimesByGlobalContext[globalAddress], runtime)) {
          return;
        }
        final encoded = json.encode(value);
        runtime.evaluate(
          'if (globalThis.__JSC_promise_result$id) {'
          '  __JSC_promise_result$id.resolve($encoded);'
          '  __JSC_promise_result$id = null;'
          '}',
        );
      })
      .catchError((Object error) {
        final globalAddress = runtime.context.pointer.address;
        if (!identical(_jscRuntimesByGlobalContext[globalAddress], runtime)) {
          return;
        }
        final encoded = json.encode(error.toString());
        runtime.evaluate(
          'if (globalThis.__JSC_promise_result$id) {'
          '  __JSC_promise_result$id.reject($encoded);'
          '  __JSC_promise_result$id = null;'
          '}',
        );
      });
  return jsValueRef;
}

Pointer _contextAwareSendMessageBridge(
  Pointer ctx,
  Pointer function,
  Pointer thisObject,
  int argumentCount,
  Pointer<Pointer> arguments,
  Pointer<Pointer> exception,
) {
  if (argumentCount < 2) return nullptr;
  final globalCtx = jSContextGetGlobalContext(ctx);
  final runtime =
      _jscRuntimesByGlobalContext[globalCtx.address] ??
      _jscRuntimesByGlobalContext[ctx.address];
  if (runtime == null) return nullptr;

  final channelFunctions = JavascriptRuntime
      .channelFunctionsRegistered[runtime.getEngineInstanceId()];
  if (channelFunctions == null) return nullptr;

  final channelName = _readJsString(ctx, arguments[0]);
  final message = _readJsString(ctx, arguments[1]);
  final handler = channelFunctions[channelName];
  if (handler == null) {
    debugPrint('[JSC Bridge] No channel $channelName registered');
    return nullptr;
  }

  final result = handler.call(jsonDecode(message));
  try {
    if (result is Future) {
      return _constructPromiseFor(runtime, result);
    }
    final encoded = json.encode(result);
    return JSValue.makeFromJSONString(runtime.context, encoded).pointer;
  } catch (error) {
    debugPrint(
      '[JSC Bridge] Could not encode return value on channel $channelName: $error',
    );
    return nullptr;
  }
}

void installContextAwareJscBridge(JavascriptRuntime runtime) {
  if (!(Platform.isIOS || Platform.isMacOS)) return;
  if (runtime is! JavascriptCoreRuntime) return;
  final globalCtx = runtime.context.pointer;
  if (globalCtx == nullptr) return;
  _jscRuntimesByGlobalContext[globalCtx.address] = runtime;
  final globalObj = jSContextGetGlobalObject(globalCtx);
  final nameCString = 'sendMessage'.toNativeUtf8();
  final jsName = jSStringCreateWithUTF8CString(nameCString);
  calloc.free(nameCString);
  try {
    final fnObj = jSObjectMakeFunctionWithCallback(
      globalCtx,
      jsName,
      Pointer.fromFunction(_contextAwareSendMessageBridge),
    );
    jSObjectSetProperty(
      globalCtx,
      globalObj,
      jsName,
      fnObj,
      js_object.JSPropertyAttributes.kJSPropertyAttributeNone,
      nullptr,
    );
  } finally {
    jSStringRelease(jsName);
  }
}

void detachContextAwareJscBridge(JavascriptRuntime runtime) {
  if (!(Platform.isIOS || Platform.isMacOS)) return;
  if (runtime is! JavascriptCoreRuntime) return;
  final globalCtx = runtime.context.pointer;
  if (identical(_jscRuntimesByGlobalContext[globalCtx.address], runtime)) {
    _jscRuntimesByGlobalContext.remove(globalCtx.address);
  }
}
