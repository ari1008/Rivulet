// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** The black and red palette approved for Tribune. Red is for progress and the live badge, white for the main button. */
object Palette {
    val background = Color(0xFF0B0B0C)
    val surface = Color(0xFF1C1C1F)
    val raised = Color(0xFF303035)
    val text = Color(0xFFF5F5F5)
    val secondary = Color(0xFFABABB2)
    val onWhite = Color(0xFF0B0B0C)
    val progress = Color(0xFFFF4B3E)
    val track = Color(0xFF5A5A60)
    val live = Color(0xFFD42A1E)
}

enum class Form { PHONE, TABLET, TV }

/** The sizes that change between a phone, a tablet and a television. */
data class Metrics(val form: Form, val margin: Dp, val gap: Dp, val wideCard: Dp, val poster: Dp, val hero: Dp) {
    val isTv get() = form == Form.TV
    val isPhone get() = form == Form.PHONE
}

val LocalMetrics = staticCompositionLocalOf<Metrics> { error("No metrics") }

fun isTelevision(context: Context): Boolean =
    (context.getSystemService(Context.UI_MODE_SERVICE) as UiModeManager).currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
        context.packageManager.hasSystemFeature("android.software.leanback")

object Type {
    val hero = TextStyle(fontSize = 34.sp, fontWeight = FontWeight.Bold, lineHeight = 38.sp)
    val page = TextStyle(fontSize = 26.sp, fontWeight = FontWeight.Bold)
    val section = TextStyle(fontSize = 19.sp, fontWeight = FontWeight.Bold)
    val button = TextStyle(fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
    val body = TextStyle(fontSize = 15.sp, lineHeight = 21.sp)
    val label = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    val small = TextStyle(fontSize = 13.sp, lineHeight = 17.sp)
}

@Composable
fun TribuneTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val television = remember { isTelevision(context) }
    val narrowest = LocalConfiguration.current.smallestScreenWidthDp
    val height = LocalConfiguration.current.screenHeightDp
    val metrics = when {
        television -> Metrics(Form.TV, 40.dp, 14.dp, 190.dp, 124.dp, 255.dp)
        narrowest >= 600 -> Metrics(Form.TABLET, 32.dp, 14.dp, 250.dp, 150.dp, (height * 0.55f).coerceIn(320f, 560f).dp)
        else -> Metrics(Form.PHONE, 16.dp, 10.dp, 210.dp, 118.dp, 453.dp)
    }
    val colors = darkColorScheme(
        primary = Color.White, onPrimary = Palette.onWhite, background = Palette.background, onBackground = Palette.text,
        surface = Palette.surface, onSurface = Palette.text, onSurfaceVariant = Palette.secondary, error = Palette.progress,
    )
    MaterialTheme(colorScheme = colors) {
        CompositionLocalProvider(LocalMetrics provides metrics, LocalContentColor provides Palette.text, LocalTextStyle provides Type.body, content = content)
    }
}
