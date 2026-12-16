package io.github.ccch1mneyyy.dsh_app.pet

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.notify.LiveActivity

/**
 * MethodChannel `dsh/pet_overlay` (Dart: `lib/pets/overlay_channel.dart`).
 *
 * Dart → here:
 * - `push {state, tier, bubble?: {id, kind, text, title?, host, sessionId, untilMs, detail?,
 *   ask?: {eventId, kind, text, approvable, choices}}, sessionId?, host?, active, foreground, packId,
 *   size, canStop, hosts: [{ref, label, current}]}`: the state PetMood reduced; nothing is reduced
 *   again here (`foreground` is read from the activity lifecycle instead);
 * - `reloadPack {id}`: a brought pet's files changed (imported again, removed); the overlay and the
 *   live activity's portrait read it again;
 * - `setEnabled {enabled}`, `setAlwaysShow {on}`, `unsnooze` → status;
 * - `status` → status; `permissionStatus` → status after adding a test window (the real check);
 * - `requestPermission` → bool: opens 「显示在其他应用上层」 for this app;
 * - `openAppDetails` → bool: the app's system info page (restricted settings, vendor switches).
 *
 * Here → Dart: `status {…}` when it changes; `openSettings` after 「宠物设置」 in the pet's menu; and
 * what the bar, the bubble and the menu ask, each answered by Dart (`lib/pets/pet_overlay_actions.dart`):
 * - `askTarget {fresh}` → `{offer, current?: {sessionId, host, line}, fresh: {host, line}, problem?, voice}`;
 * - `ask {offer, text, fresh, sessionId?, host?}` → `{sent: true}` | `{problem}`;
 * - `answer {host, sessionId, eventId, token, kind, decision?: allow|reject, choice?}` → `{result: handled|gone|failed}`;
 * - `transcribe {wav}` → `{text}` | `{problem}`; `stop {host, sessionId}`; `switchHost {host}`.
 * - `voiceFallback {text}` → `{text}` after foreground offline recording, then return to the overlay.
 * No answer (no handler yet, the engine going away) reads as null: 问一句 then hands its text to the app.
 *
 * Status: `{enabled, alwaysShow, permission: accessibility|granted|blocked|denied, canDraw,
 * accessibility, snoozed, showing, sdk, manufacturer}`.
 */
class PetOverlayPlugin : FlutterPlugin, ActivityAware {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private var activity: Activity? = null

    private var engineBinding: FlutterPlugin.FlutterPluginBinding? = null
    private var producerToken: Long? = null
    private var clipForwarder: ClipEventForwarder? = null
    private var settleForwarder: ClipSettleForwarder? = null
    private var requestCaller: ClipRequestCaller? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        if (::channel.isInitialized) channel.setMethodCallHandler(null)
        engineBinding = binding
        val currentChannel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel = currentChannel
        val assets = binding.flutterAssets
        PetOverlay.init(context) { path -> assets.getAssetFilePathByName(path) }
        var token = 0L
        val listener = object : PetOverlay.Listener {
            override fun onStatus(status: Map<String, Any?>) {
                if (PetOverlay.ownsProducer(token)) currentChannel.invokeMethod("status", status)
            }

            override fun onOpenSettings() {
                if (PetOverlay.ownsProducer(token)) currentChannel.invokeMethod("openSettings", null)
            }

            override fun call(method: String, args: Any?, reply: (Any?) -> Unit) {
                if (!PetOverlay.ownsProducer(token)) return reply(null)
                currentChannel.invokeMethod(method, args, object : MethodChannel.Result {
                    override fun success(result: Any?) = reply(result)
                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = reply(null)
                    override fun notImplemented() = reply(null)
                })
            }

            override fun requestClip(payload: Map<String, Any?>, reply: (ClipRequestReply) -> Unit) {
                requestCaller?.request(payload, reply) ?: reply(ClipRequestReply.Error("not_producer"))
            }

            override fun onClipRequestSettled(event: Map<String, Any?>) {
                settleForwarder?.forward(event)
            }

            override fun onClipDone(event: Map<String, Any?>) {
                clipForwarder?.forward(event)
            }
        }
        val sender = ClipChannelSender(currentChannel) { Log.i(TAG, it) }
        token = PetOverlay.attachProducer(listener)
        producerToken = token
        clipForwarder = ClipEventForwarder(
            ownsProducer = { PetOverlay.ownsProducer(token) },
            send = { event, result -> sender.send(event, result) },
            diagnose = { Log.i(TAG, it) },
        )
        settleForwarder = ClipSettleForwarder(
            ownsProducer = { PetOverlay.ownsProducer(token) },
            send = { event, result -> sender.sendSettled(event, result) },
            diagnose = { Log.i(TAG, it) },
        )
        requestCaller = ClipRequestCaller(
            channel = currentChannel,
            ownsProducer = { PetOverlay.ownsProducer(token) },
            diagnose = { Log.i(TAG, it) },
        )
        currentChannel.setMethodCallHandler { call, result ->
            if (!PetOverlay.ownsProducer(token)) {
                result.error("overlay_detached", "Pet overlay engine detached", null)
            } else {
                onMethodCall(call, result)
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (engineBinding !== binding) return
        channel.setMethodCallHandler(null)
        clipForwarder = null
        settleForwarder = null
        requestCaller = null
        producerToken?.let(PetOverlay::detachProducer)
        producerToken = null
        engineBinding = null
        activity = null
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "push" -> {
                (call.arguments as? Map<*, *>)?.let(PetOverlay::push)
                result.success(null)
            }
            "reloadPack" -> {
                call.argument<String>("id")?.let { id ->
                    PetOverlay.reloadPack(id)
                    LiveActivity.forgetPack(context, id)
                }
                result.success(null)
            }
            "configureCompanion" -> {
                if (PetOverlay.configureCompanion(call.argument<String>("url"), call.argument<String>("notice")))
                    result.success(PetOverlay.status())
                else result.error("companion_endpoint_invalid", "companion_endpoint_invalid", null)
            }
            "setEnabled" -> result.success(PetOverlay.setEnabled(call.argument<Boolean>("enabled") == true))
            "setAlwaysShow" -> result.success(PetOverlay.setAlwaysShow(call.argument<Boolean>("on") == true))
            "unsnooze" -> result.success(PetOverlay.unsnooze())
            "setPaused" -> result.success(PetOverlay.setPaused(call.argument<Boolean>("on") == true))
            "setPositionLocked" -> result.success(PetOverlay.setPositionLocked(call.argument<Boolean>("on") == true))
            "status" -> result.success(PetOverlay.status())
            "permissionStatus" -> result.success(PetOverlay.permissionStatus())
            "requestPermission" -> result.success(
                start(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}"))) || openAppDetails(),
            )
            "openAppDetails" -> result.success(openAppDetails())
            else -> result.notImplemented()
        }
    }

    private fun openAppDetails() =
        start(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))

    /** From the activity when there is one (stays in the app's task), else as a new task. */
    private fun start(intent: Intent): Boolean = try {
        val a = activity
        if (a != null) a.startActivity(intent) else context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: Exception) {
        false
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    companion object {
        const val CHANNEL = "dsh/pet_overlay"
        private const val TAG = "DshPetChannel"
    }
}


/**
 * Dedicated typed `requestClip` reply path. It never goes through the generic [call] which folds
 * errors/notImplemented into `null`; the four outcomes stay distinguishable for the broker.
 */
internal class ClipRequestCaller(
    private val channel: MethodChannel,
    private val ownsProducer: () -> Boolean,
    private val diagnose: (String) -> Unit = {},
) {
    fun request(payload: Map<String, Any?>, reply: (ClipRequestReply) -> Unit) {
        if (!ownsProducer()) {
            diagnose("clip_request_dropped:not_producer")
            reply(ClipRequestReply.Error("not_producer"))
            return
        }
        try {
            channel.invokeMethod("requestClip", payload, object : MethodChannel.Result {
                override fun success(result: Any?) = reply(ClipRequestReply.Success(result))

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                    reply(ClipRequestReply.Error(errorCode))

                override fun notImplemented() = reply(ClipRequestReply.NotImplemented)
            })
        } catch (e: Exception) {
            diagnose("clip_request_call_exception:${e.javaClass.simpleName}")
            reply(ClipRequestReply.Thrown(e))
        }
    }
}
