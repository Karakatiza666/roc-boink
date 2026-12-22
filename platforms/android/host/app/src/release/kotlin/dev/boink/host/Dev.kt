// The release build has no dev mode: the app's library is the APK's (the real `Dev` is in src/debug).
package dev.boink.host

import android.app.Activity
import android.content.Context

object Dev {
    fun load(context: Context) = BoinkEngine.load("boink_app")

    fun start(host: Host) {}

    fun attach(activity: Activity) {}
}
