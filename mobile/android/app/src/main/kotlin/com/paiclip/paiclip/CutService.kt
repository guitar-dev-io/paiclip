package com.paiclip.paiclip

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/** ให้ระบบไม่หยุดแอประหว่างตัดคลิป ผู้ใช้จึงสลับไปแอปอื่นได้ */
class CutService : Service() {
    private var lock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = build(this, "กำลังเตรียมงาน", 0, true)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, n)
        }
        running = true
        if (stopping) { // งานจบก่อนบริการจะเริ่มทัน
            stopSelf()
            return START_NOT_STICKY
        }
        if (lock == null) {
            lock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "paiclip:cut")
                .apply { acquire(3 * 60 * 60 * 1000L) }
        }
        return START_NOT_STICKY
    }

    // Android 15 ขึ้นไปจำกัดเวลาบริการประเภทนี้
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        lock?.let { if (it.isHeld) it.release() }
        lock = null
        running = false
        super.onDestroy()
    }

    companion object {
        private const val ID = 7
        private const val DONE_ID = 8
        private var running = false
        private var stopping = false

        private fun manager(c: Context) = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun build(c: Context, title: String, progress: Int, ongoing: Boolean): Notification {
            val id = if (ongoing) "cut" else "done"
            if (Build.VERSION.SDK_INT >= 26) {
                manager(c).createNotificationChannel(
                    if (ongoing) NotificationChannel(id, "ความคืบหน้า", NotificationManager.IMPORTANCE_LOW)
                    else NotificationChannel(id, "คลิปเสร็จและงานที่รอคุณ", NotificationManager.IMPORTANCE_DEFAULT)
                )
            }
            val open = PendingIntent.getActivity(
                c, 0,
                Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            @Suppress("DEPRECATION")
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, id) else Notification.Builder(c)
            b.setSmallIcon(R.drawable.ic_cut).setContentTitle(title).setContentIntent(open).setOnlyAlertOnce(true)
            if (ongoing) b.setOngoing(true).setProgress(100, progress, progress == 0) else b.setAutoCancel(true)
            return b.build()
        }

        fun start(c: Context) {
            stopping = false
            val i = Intent(c, CutService::class.java)
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
        }

        fun update(c: Context, title: String, progress: Int) = manager(c).notify(ID, build(c, title, progress, true))

        fun end(c: Context, message: String?) {
            // ต้องรอให้ startForeground ทำงานก่อนหยุด ไม่เช่นนั้นระบบจะปิดแอป
            stopping = true
            if (running) c.stopService(Intent(c, CutService::class.java))
            manager(c).cancel(ID)
            if (message != null) manager(c).notify(DONE_ID, build(c, message, 0, false))
        }
    }
}
