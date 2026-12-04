package com.edudrone.drone_edu_flutter

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    private val channelName = "com.edudrone.drone_edu_flutter/orientation_sensor"
    private var sensorManager: SensorManager? = null
    private var accelerometer: Sensor? = null
    private var eventSink: EventChannel.EventSink? = null
    private var sensorRegistered = false

    private var gx = 0f
    private var gy = 0f
    private var gz = 0f
    private var initialized = false
    private var candidateOrientation: String? = null
    private var candidateSinceMs = 0L
    private var lastEmittedOrientation: String? = null

    private val sensorListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            if (event.sensor.type != Sensor.TYPE_ACCELEROMETER) return
            val x = event.values[0]
            val y = event.values[1]
            val z = event.values[2]
            if (!initialized) {
                gx = x
                gy = y
                gz = z
                initialized = true
            } else {
                val alpha = 0.82f
                gx = alpha * gx + (1f - alpha) * x
                gy = alpha * gy + (1f - alpha) * y
                gz = alpha * gz + (1f - alpha) * z
            }

            // Ignore flat-on-table posture where Z dominates gravity.
            if (abs(gz) > 8.4f) {
                candidateOrientation = null
                return
            }

            val detected = when {
                abs(gx) > abs(gy) * 1.35f && abs(gx) > 4.2f ->
                    if (gx > 0f) "landscapeLeft" else "landscapeRight"
                abs(gy) > abs(gx) * 1.35f && abs(gy) > 4.2f && gy > 0f ->
                    "portraitUp"
                else -> null
            } ?: run {
                candidateOrientation = null
                return
            }

            val now = SystemClock.elapsedRealtime()
            if (detected != candidateOrientation) {
                candidateOrientation = detected
                candidateSinceMs = now
                return
            }

            if (now - candidateSinceMs >= 420L && detected != lastEmittedOrientation) {
                lastEmittedOrientation = detected
                eventSink?.success(detected)
            }
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        accelerometer = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    resetFilter()
                    registerAccelerometer()
                }

                override fun onCancel(arguments: Any?) {
                    unregisterAccelerometer()
                    eventSink = null
                }
            })
    }

    private fun resetFilter() {
        initialized = false
        candidateOrientation = null
        lastEmittedOrientation = null
    }

    private fun registerAccelerometer() {
        if (sensorRegistered || eventSink == null) return
        val sensor = accelerometer ?: return
        sensorRegistered = sensorManager?.registerListener(
            sensorListener,
            sensor,
            SensorManager.SENSOR_DELAY_UI,
        ) == true
    }

    private fun unregisterAccelerometer() {
        if (!sensorRegistered) return
        sensorManager?.unregisterListener(sensorListener)
        sensorRegistered = false
    }

    override fun onResume() {
        super.onResume()
        resetFilter()
        registerAccelerometer()
    }

    override fun onPause() {
        unregisterAccelerometer()
        super.onPause()
    }
}
