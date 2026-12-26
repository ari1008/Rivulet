// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.locks.LockCode
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.Type

/** The digits of a code, as keys a finger or a remote presses. [onCode] is told once the last one is in. */
@Composable
fun CodePad(note: String?, onCode: (String) -> Unit) {
    var typed by remember { mutableStateOf("") }
    val five = remember { FocusRequester() }
    val isTv = LocalMetrics.current.isTv
    if (isTv) LaunchedEffect(Unit) { runCatching { five.requestFocus() } }
    fun press(digit: Int) {
        if (typed.length >= PeopleStore.CODE_LENGTH) return
        typed += digit
        if (typed.length == PeopleStore.CODE_LENGTH) { val code = typed; typed = ""; onCode(code) }
    }
    val size = if (isTv) 54.dp else 68.dp
    Column(
        Modifier.onPreviewKeyEvent { event ->
            // A remote or a keyboard with digits types them.
            val digit = when (val code = event.key.nativeKeyCode) { in 7..16 -> code - 7; in 144..153 -> code - 144; else -> return@onPreviewKeyEvent false }
            if (event.type == KeyEventType.KeyDown) press(digit)
            true
        },
        Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally,
    ) {
        val told = stringResource(R.string.people_code_typed, typed.length, PeopleStore.CODE_LENGTH)
        Row(Modifier.clearAndSetSemantics { contentDescription = told }, Arrangement.spacedBy(14.dp)) {
            repeat(PeopleStore.CODE_LENGTH) { i -> Box(Modifier.size(14.dp).background(if (i < typed.length) Color.White else Color.Transparent, CircleShape).border(1.5.dp, Color.White, CircleShape)) }
        }
        // Always there, so that the keys do not move under the finger.
        Text(note ?: " ", color = Palette.progress, textAlign = TextAlign.Center)
        for (row in listOf(listOf(1, 2, 3), listOf(4, 5, 6), listOf(7, 8, 9))) Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            for (digit in row) Pressable({ press(digit) }, if (digit == 5) Modifier.focusRequester(five) else Modifier, CircleShape, outlined = false) { focused ->
                Box(Modifier.size(size).background(if (focused) Color.White else Palette.surface), Alignment.Center) { Text("$digit", color = if (focused) Palette.onWhite else Palette.text, style = Type.section) }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Spacer(Modifier.size(size))
            Pressable({ press(0) }, Modifier, CircleShape, outlined = false) { focused ->
                Box(Modifier.size(size).background(if (focused) Color.White else Palette.surface), Alignment.Center) { Text("0", color = if (focused) Palette.onWhite else Palette.text, style = Type.section) }
            }
            Pressable({ typed = typed.dropLast(1) }, Modifier, CircleShape, outlined = false, label = stringResource(R.string.people_code_erase)) { focused ->
                Box(Modifier.size(size).background(if (focused) Color.White else Color.Transparent), Alignment.Center) { Icon(Icons.back, null, Modifier.size(24.dp), if (focused) Palette.onWhite else Palette.text) }
            }
        }
    }
}

/** What a wrong code says; null once it is right. */
@Composable
fun explain(attempt: LockCode.Attempt?): String? = when (attempt) {
    LockCode.Attempt.Wrong -> stringResource(R.string.adult_wrong)
    is LockCode.Attempt.TooSoon -> stringResource(R.string.adult_wait, ((attempt.until - System.currentTimeMillis()) / 1000).coerceAtLeast(1).toInt())
    else -> null
}

/** A new code, typed twice. */
@Composable
fun NewCodePad(onChosen: (String) -> Unit) {
    var first by remember { mutableStateOf<String?>(null) }
    var differs by remember { mutableStateOf(false) }
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(stringResource(if (first == null) R.string.people_code_new else R.string.people_code_again), style = Type.label)
        CodePad(if (differs) stringResource(R.string.adult_codes_differ) else null) { code ->
            when (first) { null -> { first = code; differs = false }; code -> onChosen(code); else -> { first = null; differs = true } }
        }
    }
}
