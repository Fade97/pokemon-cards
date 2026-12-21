// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.ui.collections.label
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing

@Composable
internal fun CaptureModeSwitch(tilt: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    val camera = LumifoilTheme.colors.camera
    Row(Modifier.selectableGroup().background(camera.chip, CircleShape).padding(3.dp)) {
        for (burst in listOf(false, true)) {
            val active = burst == tilt
            Box(
                Modifier.heightIn(min = 42.dp).clip(CircleShape)
                    .background(if (active) camera.content else Color.Transparent)
                    .selectable(active, enabled, Role.Tab) { onChange(burst) }.padding(horizontal = 14.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(stringResource(if (burst) R.string.tilt_mode else R.string.capture_photo),
                    style = MaterialTheme.typography.labelLarge, color = if (active) camera.background else camera.content)
            }
        }
    }
}

@Composable
internal fun FinishPrediction.description(showScore: Boolean = true): String {
    @Composable fun Finish.title() = stringResource(if (this == Finish.NORMAL) R.string.capture_standard else label())
    return when (this) {
        is FinishPrediction.Sampling -> stringResource(R.string.tilt_progress, frames, BurstRecorder.DEFAULT_FRAMES)
        is FinishPrediction.Catalog -> stringResource(R.string.tilt_catalog, finish.title())
        is FinishPrediction.Rim -> if (showScore) stringResource(R.string.tilt_rim_score, finish.title(), score)
            else stringResource(R.string.tilt_rim_result, finish.title())
        is FinishPrediction.Estimate -> {
            val verdict = finish?.title() ?: stringResource(R.string.tilt_unsure)
            if (showScore) stringResource(R.string.tilt_prediction, verdict, reverseScore)
            else stringResource(R.string.tilt_verdict, verdict)
        }
        FinishPrediction.TooStill -> stringResource(R.string.tilt_more)
        FinishPrediction.Glare -> stringResource(R.string.tilt_glare)
        FinishPrediction.Unsupported -> stringResource(R.string.tilt_unsupported)
    }
}

@Composable
internal fun TiltStatus(vm: LabViewModel, burst: BurstState, labels: PhotoLabels) {
    val engine by vm.engineState.collectAsStateWithLifecycle()
    val live by vm.live.collectAsStateWithLifecycle()
    val card = live.result?.best?.card
    val current = card?.takeUnless { live.outdated }
    val count = burst.recording
    val prediction = live.finish?.takeIf { current != null && count == null && live.stable }
    val hint = when {
        count != null && current?.key != burst.card -> stringResource(R.string.tilt_return, burst.card.orEmpty())
        count != null -> stringResource(R.string.tilt_progress, count, burst.frames)
        engine is EngineState.Failed -> stringResource(R.string.tilt_pack)
        engine is EngineState.Loading -> stringResource(R.string.scan_lab_loading)
        prediction != null && current != null -> stringResource(R.string.tilt_card, current.name, current.key)
        labels.forBurst(BurstLight.ROOM, false) == null -> stringResource(R.string.tilt_label_note)
        current == null || !live.stable -> stringResource(R.string.tilt_hold)
        else -> stringResource(R.string.tilt_ready, current.name, current.key)
    }
    val saved = when {
        burst.savedFinish != null -> stringResource(R.string.tilt_saved_prediction, burst.saved,
            burst.savedFinish.description(showScore = false))
        burst.saved > 0 -> stringResource(R.string.tilt_saved_count, burst.saved)
        prediction != null && labels.forBurst(BurstLight.ROOM, false) == null -> stringResource(R.string.tilt_label_note)
        prediction != null -> stringResource(R.string.tilt_preview_hint)
        else -> ""
    }
    TiltStatusContent(hint, prediction, saved, count?.let { it.toFloat() / burst.frames })
}

@Composable
internal fun TiltStatusContent(hint: String, prediction: FinishPrediction?, saved: String, progress: Float?) {
    // CameraX may reconfigure the stream even for a one-pixel change in PreviewView height.
    // Reserve the same two title lines and one caption for every state, including empty text.
    val typography = MaterialTheme.typography
    val density = LocalDensity.current
    val titleLine = with(density) { typography.titleSmall.lineHeight.toDp() }
    val captionLine = with(density) { typography.bodySmall.lineHeight.toDp() }
    Column(Modifier.fillMaxWidth().padding(vertical = Spacing.md), verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        Column(Modifier.height(titleLine * 2)) {
            Text(hint, Modifier.weight(1f),
                style = typography.titleSmall, maxLines = if (prediction == null) 2 else 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            if (prediction != null) {
                Text(prediction.description(), Modifier.weight(1f), style = typography.titleSmall, maxLines = 1,
                    color = MaterialTheme.colorScheme.primary, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            }
        }
        Box(Modifier.fillMaxWidth().height(captionLine), contentAlignment = Alignment.CenterStart) {
            if (progress == null) {
                Text(saved, style = typography.bodySmall, maxLines = 1, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            } else {
                LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

/** Light is derived from the observed torch state, otherwise the selected ambient light. */
@Composable
internal fun TiltShutter(vm: LabViewModel, labels: PhotoLabels, ready: Boolean, torch: Boolean) {
    val burst by vm.burst.collectAsStateWithLifecycle()
    val live by vm.live.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val camera = LumifoilTheme.colors.camera
    var ambient by rememberSaveable { mutableStateOf(BurstLight.ROOM) }
    val selected = labels.forBurst(ambient, torch)
    val recording = burst.recording != null
    val enabled = recording || (ready && selected != null && live.stable && !live.outdated)
    val label = stringResource(if (recording) R.string.scan_lab_burst_cancel else R.string.tilt_record)
    val savedMessage = stringResource(R.string.tilt_saved, burst.card.orEmpty())
    var lastSaved by remember { mutableIntStateOf(burst.saved) }
    LaunchedEffect(burst.saved, burst.error) {
        if (burst.saved > lastSaved) {
            lastSaved = burst.saved
            Toast.makeText(context, savedMessage, Toast.LENGTH_SHORT).show()
        } else if (burst.error != null) {
            Toast.makeText(context, R.string.capture_failed, Toast.LENGTH_LONG).show()
        }
    }
    val light = when {
        torch -> R.string.tilt_torch
        ambient == BurstLight.DAYLIGHT -> R.string.tilt_daylight
        else -> R.string.tilt_room
    }
    CameraTool(R.drawable.ic_sun, light, !recording && !torch) {
        ambient = if (ambient == BurstLight.ROOM) BurstLight.DAYLIGHT else BurstLight.ROOM
    }
    val color = if (enabled) camera.reading else camera.faint
    Box(
        Modifier.size(72.dp).focusRing(CircleShape).clip(CircleShape).border(3.dp, color, CircleShape)
            .clickable(enabled, role = Role.Button) {
                if (recording) vm.cancelBurst() else if (selected != null) vm.startBurst(selected, torch)
            }.semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        if (recording) {
            Box(Modifier.size(26.dp).background(color, RoundedCornerShape(6.dp)))
        } else {
            Icon(painterResource(R.drawable.ic_tilt_burst), null, Modifier.size(54.dp)
                .background(color, CircleShape).padding(13.dp), tint = camera.background)
        }
    }
}
