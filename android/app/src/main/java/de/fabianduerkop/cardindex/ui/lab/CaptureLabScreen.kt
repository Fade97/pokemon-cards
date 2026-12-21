// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.Manifest
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.ImageCapture
import androidx.camera.core.TorchState
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.Observer
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import coil3.compose.AsyncImage
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.recognition.ScanGuide
import de.fabianduerkop.cardindex.ui.LocalLibraryTools
import de.fabianduerkop.cardindex.ui.collections.StatusBarIcons
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.scan.*
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing

private enum class CapturePanel { LABELS, SESSION, EDIT, OPTIONS }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CaptureLabScreen(onBack: () -> Unit, onDiagnostics: () -> Unit, vm: CaptureViewModel = viewModel()) {
    StatusBarIcons(darkIcons = false, restore = !LocalLibraryTools.current.dark)
    val context = LocalContext.current
    val camera = LumifoilTheme.colors.camera
    var panel by rememberSaveable { mutableStateOf<CapturePanel?>(null) }
    var editId by rememberSaveable { mutableStateOf<String?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { it?.let(vm::pick) }
    LaunchedEffect(vm) {
        vm.notices.collect { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() }
    }
    var tilt by rememberSaveable { mutableStateOf(false) }
    // Keep a tablet's starting layout during a burst. Phones stay in portrait throughout the app.
    if (tilt) {
        LocalActivity.current?.let { activity ->
            DisposableEffect(activity) {
                val previous = activity.requestedOrientation
                if (previous == ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED) {
                    activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LOCKED
                }
                onDispose { activity.requestedOrientation = previous }
            }
        }
    }
    // Load the engine only when tilt capture is requested. Photo-only sessions need no packs.
    val recorder = if (tilt) viewModel<LabViewModel>() else null
    val burst = recorder?.burst?.collectAsStateWithLifecycle()?.value
    val recording = burst?.recording != null
    val exit: () -> Unit = {
        when {
            recording -> recorder.cancelBurst()
            vm.selected != null -> vm.discard()
            else -> onBack()
        }
    }
    BackHandler(enabled = vm.selected != null || vm.busy || recording) { if (!vm.busy) exit() }

    BoxWithConstraints(Modifier.fillMaxSize().background(camera.background).statusBarsPadding().displayCutoutPadding()) {
        val landscape = maxWidth > maxHeight && maxWidth >= 540.dp
        val dock: @Composable (Modifier) -> Unit = { modifier ->
            CaptureDock(vm, modifier, onLabels = { panel = CapturePanel.LABELS },
                onSession = { panel = CapturePanel.SESSION }, burst = burst) {
                if (recorder != null && burst != null) TiltStatus(recorder, burst, vm.labels)
            }
        }
        val cameraPane: @Composable (Modifier) -> Unit = { modifier ->
            CameraPane(
                vm, modifier, recorder, recording, onTilt = { tilt = it }, onBack = exit, onOptions = { panel = CapturePanel.OPTIONS },
                onPick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
            )
        }
        if (landscape) {
            Row(Modifier.fillMaxSize().navigationBarsPadding()) {
                cameraPane(Modifier.weight(1f))
                dock(Modifier.width(minOf(350.dp, this@BoxWithConstraints.maxWidth * .44f)).align(Alignment.CenterVertically))
            }
        } else {
            Column(Modifier.fillMaxSize()) {
                cameraPane(Modifier.weight(1f))
                dock(Modifier.fillMaxWidth().heightIn(max = this@BoxWithConstraints.maxHeight * .42f))
            }
        }
    }

    val close = { panel = null }
    if (panel != null) {
        ModalBottomSheet(
            onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = MaterialTheme.colorScheme.surface,
        ) {
            when (panel) {
                CapturePanel.OPTIONS -> Column(Modifier.padding(horizontal = Spacing.gutter).padding(bottom = Spacing.lg)) {
                    Text(stringResource(R.string.capture_lab), style = MaterialTheme.typography.titleLarge)
                    if (BurstUpload.paired(context)) {
                        var enabled by remember { mutableStateOf(BurstUpload.enabled(context)) }
                        var counts by remember { mutableStateOf<Pair<Int, Int>?>(null) }
                        LaunchedEffect(enabled) {
                            do {
                                counts = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                                    BurstUpload.counts(context)
                                }
                                kotlinx.coroutines.delay(2000)
                            } while (enabled && counts?.first != counts?.second)
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(R.string.burst_sync), Modifier.weight(1f))
                            Switch(enabled, { value ->
                                BurstUpload.setEnabled(context, value)
                                enabled = BurstUpload.enabled(context)
                            })
                        }
                        Text(stringResource(R.string.burst_sync_detail), style = MaterialTheme.typography.bodyMedium)
                        counts?.let { (sent, total) ->
                            Text(stringResource(R.string.burst_sync_count, sent, total), Modifier.padding(vertical = Spacing.sm))
                        }
                    } else {
                        Text(stringResource(R.string.capture_local), Modifier.padding(vertical = Spacing.md))
                    }
                    TextAction(stringResource(R.string.capture_diagnostics), { close(); onDiagnostics() }, alignToText = true)
                }
                CapturePanel.LABELS -> LabelEditor(vm.labels, vm.photos, null, close, tilt = tilt) {
                    vm.selectLabels(it)
                    close()
                }
                CapturePanel.SESSION -> SessionList(vm.photos, close) {
                    editId = it.id
                    panel = CapturePanel.EDIT
                }
                CapturePanel.EDIT -> {
                    val photo = vm.photos.find { it.id == editId }
                    if (photo != null) {
                        LabelEditor(photo.labels, vm.photos, photo, { panel = CapturePanel.SESSION }) {
                            vm.edit(photo, it)
                            panel = CapturePanel.SESSION
                        }
                    }
                }
                null -> Unit
            }
        }
    }
}

@Composable
private fun CameraPane(
    vm: CaptureViewModel,
    modifier: Modifier,
    recorder: LabViewModel?,
    recording: Boolean,
    onTilt: (Boolean) -> Unit,
    onBack: () -> Unit,
    onOptions: () -> Unit,
    onPick: () -> Unit,
) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val camera = LumifoilTheme.colors.camera
    fun allowed() = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    var granted by remember { mutableStateOf(allowed()) }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { granted = allowed() }
    val picked = vm.selected
    val live = granted && picked == null
    val controller = remember(live, recorder) {
        if (!live) null
        else if (recorder != null) recorder.analysisCamera(context, tilt = true)
        else LifecycleCameraController(context).apply {
            setEnabledUseCases(CameraController.IMAGE_CAPTURE)
            imageCaptureMode = ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY
            isTapToFocusEnabled = false
        }
    }
    var failed by remember(controller) { mutableStateOf(false) }
    var torch by remember(controller) { mutableStateOf(false) }
    var hasFlash = false
    var ready = false
    if (controller != null) key(controller) {
        if (recorder != null) {
            LifecycleStartEffect(controller) {
                onStopOrDispose { recorder.stopBurstPreview() }
            }
        }
        DisposableEffect(controller, owner) {
            controller.bindToLifecycle(owner)
            onDispose {
                if (recorder != null) controller.clearImageAnalysisAnalyzer()
                controller.unbind()
            }
        }
        val info = CameraProblemWatcher(controller, owner) { problem ->
            failed = problem != null
            if (problem != null && recorder != null) recorder.stopBurstPreview()
        }
        GuideCamera(controller, info, owner)
        hasFlash = info?.hasFlashUnit() == true
        ready = info != null && !failed
        DisposableEffect(info, owner) {
            val observer = Observer<Int> { torch = it == TorchState.ON }
            info?.torchState?.observe(owner, observer)
            onDispose { info?.torchState?.removeObserver(observer) }
        }
    }

    Column(modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Spacing.md, vertical = Spacing.xs),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack, enabled = !vm.busy, modifier = Modifier.background(camera.chip, CircleShape)) {
                Icon(painterResource(R.drawable.ic_arrow_back), stringResource(R.string.action_back), tint = camera.content)
            }
            if (picked == null) {
                CaptureModeSwitch(recorder != null, !recording && !vm.busy, onTilt)
            } else {
                Text(stringResource(R.string.capture_lab), color = camera.content, style = MaterialTheme.typography.titleMedium)
            }
            IconButton(onClick = onOptions, enabled = !vm.busy && !recording, modifier = Modifier.background(camera.chip, CircleShape)) {
                Icon(painterResource(R.drawable.ic_more), stringResource(R.string.scan_options), tint = camera.content)
            }
        }
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            when {
                vm.loadFailed || failed -> Text(
                    stringResource(when {
                        vm.loadFailed -> R.string.capture_load_error
                        recorder != null -> R.string.tilt_unavailable
                        else -> R.string.capture_unavailable
                    }),
                    Modifier.padding(Spacing.lg), color = camera.content, textAlign = TextAlign.Center,
                )
                picked != null -> AsyncImage(picked, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                controller == null -> Column(
                    Modifier.verticalScroll(rememberScrollState()).padding(Spacing.gutter),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.md),
                ) {
                    Text(stringResource(R.string.capture_permission), color = camera.content, textAlign = TextAlign.Center)
                    FilledTonalButton(onClick = { request.launch(Manifest.permission.CAMERA) }) {
                        Text(stringResource(R.string.scan_camera_allow))
                    }
                }
                else -> key(controller) { LiveFrame(controller, vm.labels, recorder) }
            }
        }
        Row(
            Modifier.fillMaxWidth().padding(vertical = Spacing.md), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceEvenly,
        ) {
            if (recorder != null) {
                TiltShutter(recorder, vm.labels, ready && !vm.busy && !vm.loadFailed, torch)
            } else {
                CameraTool(R.drawable.ic_capture_gallery, R.string.scan_lab_gallery, !vm.busy, onPick)
                val enabled = !vm.busy && !vm.loadFailed && (ready || picked != null)
                val label = stringResource(if (picked != null) R.string.capture_import else R.string.capture_shutter)
                Box(
                    Modifier.size(72.dp).focusRing(CircleShape).clip(CircleShape)
                        .border(3.dp, if (enabled) camera.content else camera.faint, CircleShape)
                        .clickable(enabled, role = Role.Button) { vm.capture(controller) }
                        .semantics { contentDescription = label }.padding(7.dp)
                        .background(if (enabled) camera.content else camera.faint, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    if (vm.busy) CircularProgressIndicator(Modifier.size(28.dp), color = camera.content)
                    else if (picked != null) Icon(painterResource(R.drawable.ic_check), null, tint = camera.background)
                }
            }
            if (picked != null) CameraTool(R.drawable.ic_close, R.string.capture_discard, !vm.busy, vm::discard)
            else CameraTool(R.drawable.ic_flash, if (torch) R.string.scan_light_off else R.string.scan_light, hasFlash && !vm.busy && !recording) {
                controller?.enableTorch(!torch)
            }
        }
    }
}

@Composable
internal fun CameraTool(icon: Int, label: Int, enabled: Boolean, click: () -> Unit) {
    val camera = LumifoilTheme.colors.camera
    val color = if (enabled) camera.content else camera.faint
    Column(
        Modifier.width(88.dp).heightIn(min = 52.dp).clickable(enabled, role = Role.Button, onClick = click),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        Icon(painterResource(icon), null, tint = color)
        Text(stringResource(label), color = color, style = MaterialTheme.typography.labelMedium, textAlign = TextAlign.Center)
    }
}

@Composable
private fun LiveFrame(controller: LifecycleCameraController, labels: PhotoLabels, recorder: LabViewModel?) {
    val camera = LumifoilTheme.colors.camera
    var taps by remember { mutableIntStateOf(0) }
    AndroidView(
        factory = { context ->
            PreviewView(context).apply {
                implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                scaleType = PreviewView.ScaleType.FIT_CENTER
                this.controller = controller
            }
        },
        modifier = Modifier.fillMaxSize(),
    )
    if (recorder != null) {
        val live by recorder.live.collectAsStateWithLifecycle()
        if (live.frameWidth > 0) {
            FrameOverlay(
                live.frameWidth, live.frameHeight, ScanGuide.forFrame(live.frameWidth, live.frameHeight).box,
                live.outline?.quad, outlineColor(live, camera), scanner = true,
            )
        }
    }
    Canvas(Modifier.fillMaxSize().pointerInput(controller) {
        detectTapGestures { controller.focusOnGuide(); taps++ }
    }) {
        if (recorder != null || labels.subject == CardSubject.NO_CARD) return@Canvas
        val ratio = if (labels.part == SplitPart.TOGETHER) 126f / 88 else 63f / 88
        val h = minOf(size.height, size.width / ratio) * .85f
        val w = h * ratio
        drawScanCorners(Rect(center.x - w / 2, center.y - h / 2, center.x + w / 2, center.y + h / 2), camera.reading)
    }
    FocusCue(taps, Modifier)
}
