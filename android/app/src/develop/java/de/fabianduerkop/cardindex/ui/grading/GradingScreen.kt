// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.ImageCapture
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.asImageBitmap
import de.fabianduerkop.cardindex.ui.lab.BurstUpload
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.ui.components.DetailScaffold
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.scan.CameraProblemWatcher

@Composable
internal fun GradingEntry(onOpen: () -> Unit) {
    TextAction(stringResource(R.string.grading_title), onClick = onOpen)
}

@Composable
internal fun GradingScreen(onBack: () -> Unit) {
    val session = viewModel<GradingSession>()
    val app = LocalContext.current.applicationContext
    LaunchedEffect(session.sample) {
        val store = CenteringStore(app)
        session.offerProfile(withContext(Dispatchers.IO) { store.local() })
        withContext(Dispatchers.IO) { store.refresh() }?.let(session::offerProfile)
    }
    var confirm by remember { mutableStateOf(false) }
    val exit: () -> Unit = {
        if (!session.busy) {
            when {
                session.outline != null -> session.retakeOutline()
                session.front.shots.isEmpty() -> onBack()
                else -> confirm = true
            }
        }
    }
    BackHandler(onBack = exit)
    if (confirm) AlertDialog(
        onDismissRequest = { confirm = false },
        title = { Text("Discard this inspection?") },
        text = { Text("Photos and notes are kept only while this screen is open.") },
        confirmButton = { TextButton(onClick = onBack) { Text("Discard") } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Keep checking") } },
    )
    DetailScaffold(stringResource(R.string.grading_title), onBack = exit) { padding ->
        Box(Modifier.padding(padding).consumeWindowInsets(padding).fillMaxSize()) {
            key(session.stage, session.current.review != null) {
                val pending = session.outline
                when {
                    pending != null -> OutlinePane(session, pending)
                    session.stage == Stage.QUEUED -> Saved(session)
                    session.busy && session.current.review != null -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                    session.stage == Stage.RESULT -> Report(session)
                    session.calibration && session.current.review != null -> PhotoCheck(session)
                    session.current.review != null -> ReviewPane(session)
                    else -> CapturePane(session)
                }
                if (session.saveFailed && session.current.review != null) {
                    Surface(Modifier.align(Alignment.TopCenter), color = MaterialTheme.colorScheme.errorContainer) {
                        Text("Could not save. Check free space and retry.", Modifier.padding(8.dp))
                    }
                }
            }
        }
    }
}

internal val lights = listOf("Diffuse", "Left", "Right")
internal val Stage.label get() = if (this == Stage.FRONT) "Front" else "Back"

internal fun Problem.hint() = when (this) {
    Problem.CAMERA -> "Camera unavailable. Close other camera apps and try again."
    Problem.OUTLINE -> "Couldn’t trace all four edges automatically."
    Problem.PERSPECTIVE -> "Check the four corners. If the card looks skewed, hold the phone parallel and retake."
    Problem.ROTATION -> "Check the orientation. Retake if the top of the card is not facing up."
    Problem.MARGIN -> "Part of the surrounding mat is missing. Leave at least 5 mm on all sides."
    Problem.RESOLUTION -> "The card is too small. Move closer until it fills the guide."
    Problem.GLARE -> "Too much reflection. Move the lamp farther to the side."
    Problem.DARK -> "Too dark. Add soft light."
    Problem.BLUR -> "Too little fine detail. Tap to focus and hold still."
    Problem.DIFFERENT -> "The pictures do not match. Keep the same side upright and move only the lamp."
    Problem.TURN -> "This looks like the front. Turn the card over."
    Problem.LIGHT -> "Too little lighting change. Move the lamp lower and to the side."
    Problem.PROCESSING -> "Could not analyse this photo. Try again."
}

@Composable
private fun CapturePane(session: GradingSession) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    fun allowed() = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    var granted by remember { mutableStateOf(allowed()) }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { granted = allowed() }
    if (!granted) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Inspect both sides under three lights. Standard inspections stay on this device. Calibration sync is optional.")
            Button(onClick = { request.launch(Manifest.permission.CAMERA) }) { Text("Allow camera") }
        }
        return
    }

    val controller = remember(context) {
        LifecycleCameraController(context).apply {
            setEnabledUseCases(CameraController.IMAGE_CAPTURE)
            isAutoRotationEnabled = false
            isPinchToZoomEnabled = false
            imageCaptureMode = ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY
        }
    }
    var failed by remember { mutableStateOf(false) }
    DisposableEffect(controller, owner) {
        controller.bindToLifecycle(owner)
        onDispose { controller.unbind() }
    }
    val info = CameraProblemWatcher(controller, owner) { failed = it != null }
    val n = session.current.shots.size
    val step = if (session.stage == Stage.FRONT) n + 1 else n + 4
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().weight(1f).background(Color.Black)) {
            AndroidView(factory = {
                PreviewView(it).apply {
                    implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                    scaleType = PreviewView.ScaleType.FIT_CENTER
                    this.controller = controller
                }
            }, modifier = Modifier.fillMaxSize())
            Canvas(Modifier.fillMaxSize()) {
                val h = minOf(size.height, size.width * H / W) * .86f
                val w = h * W / H
                drawRect(Color.White.copy(alpha = .8f), Offset(center.x - w / 2, center.y - h / 2),
                    Size(w, h), style = Stroke(1.5.dp.toPx()))
            }
        }
        Column(Modifier.fillMaxWidth().weight(.85f, fill = false).verticalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (step == 1 && !session.busy) CalibrationOptions(session)
            else if (session.calibration) Text("Calibration · ${session.sample}")
            Text("${session.stage.label}   ·   ${lights[n]}   ·   $step / 6", style = MaterialTheme.typography.titleLarge)
            Text(when (n) {
                0 -> "Lay the bare card on a dark mat in soft light. Leave 5 mm visible around it. Hold the phone parallel. Tap to focus."
                1 -> "Keep the card still. Shine a lamp across the surface from the left at a low angle."
                else -> "Move the same lamp to the right. Keep the card and phone in position."
            })
            if (session.current.shots.lastOrNull()?.limitedDetail == true) {
                Text("Limited detail. For finer marks, undo and move closer.", style = MaterialTheme.typography.bodySmall)
            }
            if (session.busy) LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
            val problem = if (failed) Problem.CAMERA else session.problem
            if (problem != null) Text(problem.hint(), color = MaterialTheme.colorScheme.error)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (n > 0) TextButton(onClick = session::undo, enabled = !session.busy) { Text("Undo") }
                else if (session.stage == Stage.BACK) TextButton(
                    onClick = { session.showStage(Stage.FRONT) }, enabled = !session.busy,
                ) { Text("Review front") }
                Button(
                    onClick = { session.shoot(controller, ContextCompat.getMainExecutor(context)) },
                    enabled = session.profile != null && !session.busy && !failed && info != null, modifier = Modifier.weight(1f),
                ) { Text(if (session.busy) "Checking…" else "Take photo") }
            }
        }
    }
}

@Composable
private fun Report(session: GradingSession) {
    val front = checkNotNull(session.front.review)
    val back = checkNotNull(session.back.review)
    val range = grade(front, back)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Experimental estimate", style = MaterialTheme.typography.titleMedium)
        Text(if (range == null) "Unrated" else "${range.first}–${range.last} / 10",
            style = MaterialTheme.typography.displaySmall, color = MaterialTheme.colorScheme.primary)
        Text(if (range == null) "Both sides need measurable, verified borders for a range."
            else "A rough local estimate based on the most uneven border and confirmed wear. This scale has not been validated against professional grades.")
        if (range != null) {
            var expanded by remember { mutableStateOf(false) }
            TextButton(onClick = { expanded = !expanded }) { Text("How the range works") }
            if (expanded) Text(
                "The widest border share on either side, rounded to the nearest percent, sets the ceiling. Up to 55% allows 10, " +
                    "60% allows 9, 65% allows 8, 70% allows 7 and anything wider allows 6. " +
                    "Wear starts at 10 and subtracts 1 for each minor mark, 3 for visible and 6 for major. " +
                    "The lower ceiling sets the upper end (minimum 2). The range extends up to two points below it.",
                style = MaterialTheme.typography.bodyMedium,
            )
        }
        if ((session.front.shots + session.back.shots).any { it.limitedDetail }) {
            Text("Limited detail · Some photos were below 1260 × 1760 card pixels. Retake closer for fine wear.")
        }
        Text("Glare, print lines, dents and fine scratches can be missed. Finish does not affect the score.")
        HorizontalDivider()
        for ((stage, review) in listOf(Stage.FRONT to front, Stage.BACK to back)) {
            Text(stage.label, style = MaterialTheme.typography.titleLarge)
            CenteringSummary(review.borders)
            if (stage == Stage.FRONT) Text("Finish · ${review.foil.label}")
            val marks = review.marks.filter { it.verdict != Verdict.DISMISS }
            if (marks.isEmpty()) Text("No confirmed marks")
            for (mark in marks) Text("${mark.type.label} · ${mark.verdict.label} · ${mark.location()}")
            OutlinedButton(onClick = { session.showStage(stage) }) { Text("Review ${stage.label.lowercase()}") }
        }
        Text("Photos and observations are discarded when you leave or start another card.", style = MaterialTheme.typography.bodySmall)
        Button(onClick = session::reset, modifier = Modifier.fillMaxWidth()) { Text("Next card") }
    }
}

@Composable
private fun CalibrationOptions(session: GradingSession) {
    val context = LocalContext.current
    session.profile?.let { profile ->
        Text("TAG centering · ${profile.cards} cards · v${profile.revision}", style = MaterialTheme.typography.bodySmall)
    }
    if (!BurstUpload.paired(context)) {
        Text("Calibration requires a paired Dev installation.", style = MaterialTheme.typography.bodySmall)
        return
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("Calibration", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
        Switch(session.calibration, { session.calibration = it })
    }
    if (!session.calibration) return
    Text("Label on PC. Completed sets sync privately to Vulcan via R2. Sends six photos with a narrow strip of the mat, predictions, time, app version and phone model.",
        style = MaterialTheme.typography.bodySmall)
    QueueStatus()
}

@Composable
private fun QueueStatus() {
    val context = LocalContext.current
    var count by remember { mutableIntStateOf(-1) }
    var paused by remember { mutableStateOf(calibrationPaused(context)) }
    LaunchedEffect(context) {
        while (true) {
            count = withContext(Dispatchers.IO) { pending(context).size }
            delay(2000)
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(if (count < 0) "Checking…" else if (paused) "Paused · $count pending"
            else if (count == 0) "All sent" else "$count pending", Modifier.weight(1f))
        if (count > 0 && !paused) TextButton(onClick = { resumeCalibration(context) }) { Text("Retry") }
        TextButton(onClick = {
            pauseCalibration(context, !paused)
            paused = calibrationPaused(context)
        }) { Text(if (paused) "Resume" else "Pause sync") }
    }
}

@Composable
private fun PhotoCheck(session: GradingSession) {
    val context = LocalContext.current
    var light by remember { mutableIntStateOf(0) }
    val front = session.stage == Stage.FRONT
    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("${session.stage.label} · ${session.sample}", style = MaterialTheme.typography.titleLarge)
        if (session.current.shots.any { it.limitedDetail }) Text("Limited detail · Retake closer for fine wear.")
        Image(session.current.shots[light].image.asImageBitmap(), lights[light], Modifier.weight(1f).fillMaxWidth())
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            lights.forEachIndexed { index, name ->
                FilterChip(light == index, { light = index }, { Text(name) })
            }
        }
        Button(onClick = { session.submit(context) }, modifier = Modifier.fillMaxWidth()) {
            Text(if (front) "Turn card over" else "Finish and sync to PC")
        }
        TextButton(onClick = session::retry) { Text("Retake this side") }
    }
}

@Composable
private fun Saved(session: GradingSession) {
    Column(Modifier.padding(20.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Calibration saved · ${session.sample}", style = MaterialTheme.typography.titleLarge)
        Text("Vulcan checks for uploads every five minutes. You can close the screen now.")
        QueueStatus()
        Button(onClick = session::reset) { Text("Next card") }
    }
}
