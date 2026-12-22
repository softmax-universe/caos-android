package dev.caos.demo.hello

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/** The whole demo: one screen saying which build is installed. */
class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val version = packageManager.getPackageInfo(packageName, 0).versionName
        setContentView(TextView(this).apply {
            text = "Hello from caos!\n$version"
            textSize = 24f
            gravity = Gravity.CENTER
        })
    }
}
