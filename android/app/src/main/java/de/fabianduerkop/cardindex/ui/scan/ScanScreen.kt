// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.scan

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.text.format.Formatter
import android.util.Size
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.TorchState
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.Observer
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.collections.Milestone
import de.fabianduerkop.cardindex.data.db.CollectionSummary
import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.data.scan.FirstGoal
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.ReviewReason
import de.fabianduerkop.cardindex.model.finishOrder
import de.fabianduerkop.cardindex.recognition.RefCard
import de.fabianduerkop.cardindex.recognition.ScanGuide
import de.fabianduerkop.cardindex.ui.collections.formatDate
import de.fabianduerkop.cardindex.ui.collections.valueBasisName
import de.fabianduerkop.cardindex.ui.components.ChoiceChip
import de.fabianduerkop.cardindex.ui.components.JoinedText
import de.fabianduerkop.cardindex.ui.components.NoticeTone
import de.fabianduerkop.cardindex.ui.components.PrimaryButton
import de.fabianduerkop.cardindex.ui.components.SecondaryButton
import de.fabianduerkop.cardindex.ui.components.StatusNotice
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.components.numberWithTotal
import de.fabianduerkop.cardindex.ui.components.rememberReducedMotion
import de.fabianduerkop.cardindex.ui.review.VariantChoices
import de.fabianduerkop.cardindex.ui.theme.CameraColors
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import kotlin.coroutines.resume
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine

/** Continuous scan. The viewfinder stays clear while the dock keeps the session and last decision in reach. */
@Composable
fun ScanScreen(
    modifier: Modifier = Modifier,
    onOpenReview: () -> Unit = {},
    onOpenSearch: () -> Unit = {},
    onOpenCard: (String, String) -> Unit = { _, _ -> },
    onOpenLab: () -> Unit = {},
    onOpenLanguages: () -> Unit = {},
    onOpenCollections: () -> Unit = {},
    onOpenSet: (setId: String) -> Unit = {},
    viewModel: ScanViewModel = viewModel(),
) {
    val context = LocalContext.current
    var granted by remember { mutableStateOf(hasCameraPermission(context)) }
    // Set after the user said no once: Android may stop asking, so the screen also offers the app settings.
    var denied by rememberSaveable { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        granted = it
        denied = !it
    }
    // Coming back from the app settings (or a revoked permission) must show the right state without a restart.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { granted = hasCameraPermission(context) }
    val engine by viewModel.engineState.collectAsStateWithLifecycle()
    val packWait by viewModel.packWait.collectAsStateWithLifecycle()
    // The lab is a test bench for the models; release builds don't offer it.
    val debuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    BackHandler(onBack = onOpenCollections)
    LightStatusBarIcons()
    Box(
        modifier.fillMaxSize().background(LumifoilTheme.colors.camera.background)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top)),
    ) {
        when {
            engine is ScanEngineState.Failed -> ScanMessage(onOpenCollections, onOpenSearch) {
                StatusNotice(
                    stringResource(R.string.scan_engine_failed, (engine as ScanEngineState.Failed).message),
                    tone = NoticeTone.ERROR,
                )
                if (debuggable) SecondaryButton(stringResource(R.string.scan_open_lab), onOpenLab)
            }
            engine is ScanEngineState.NoLanguages -> ScanMessage(onOpenCollections, onOpenSearch) {
                val wait = packWait
                if (wait == null) {
                    StatusNotice(stringResource(R.string.scan_no_languages), tone = NoticeTone.WARNING)
                } else {
                    PackWaitNotice(wait)
                }
                val broken = (engine as ScanEngineState.NoLanguages).broken
                if (broken.isNotEmpty()) {
                    StatusNotice(
                        stringResource(R.string.scan_broken_languages, broken.sorted().joinToString { languageName(it) }),
                        tone = NoticeTone.ERROR,
                    )
                }
                PrimaryButton(stringResource(R.string.scan_open_languages), onOpenLanguages)
                if (debuggable) SecondaryButton(stringResource(R.string.scan_open_lab), onOpenLab)
            }
            !granted -> ScanMessage(onOpenCollections, onOpenSearch) {
                if (denied) {
                    StatusNotice(stringResource(R.string.scan_camera_denied), tone = NoticeTone.WARNING)
                } else {
                    Text(stringResource(R.string.scan_camera_rationale_live), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                PrimaryButton(
                    stringResource(if (denied) R.string.scan_camera_ask_again else R.string.scan_camera_allow),
                    onClick = { permission.launch(Manifest.permission.CAMERA) },
                    modifier = Modifier.fillMaxWidth(),
                )
                if (denied) {
                    SecondaryButton(
                        stringResource(R.string.scan_camera_settings),
                        onClick = { context.startActivity(appSettings(context)) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            else -> LiveScan(viewModel, engine, onOpenReview, onOpenLab.takeIf { debuggable }, onOpenCollections, onOpenSet, onOpenCard, onOpenSearch, onOpenLanguages)
        }
    }
}

/** The first languages are downloading or waiting for a network: scanning starts when they are in. */
@Composable
private fun PackWaitNotice(wait: PackWait) {
    val context = LocalContext.current
    val size = { bytes: Long -> Formatter.formatShortFileSize(context, bytes) }
    val text = when (wait) {
        is PackWait.Downloading ->
            if (wait.total > 0) {
                stringResource(R.string.scan_packs_downloading, size(wait.done), size(wait.total))
            } else {
                stringResource(R.string.scan_packs_starting)
            }
        PackWait.Installing -> stringResource(R.string.scan_packs_installing)
        is PackWait.Waiting -> stringResource(if (wait.wifiOnly) R.string.scan_packs_waiting_wifi else R.string.scan_packs_waiting)
    }
    StatusNotice(text)
    if (wait is PackWait.Downloading) {
        if (wait.total > 0) {
            LinearProgressIndicator(
                progress = { (wait.done.toFloat() / wait.total).coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth(),
            )
        } else {
            LinearProgressIndicator(Modifier.fillMaxWidth())
        }
    }
}

/** Light status bar icons while this is shown, then back to what they were. */
@Composable
private fun LightStatusBarIcons() {
    val view = LocalView.current
    val window = view.context.findActivity()?.window
    DisposableEffect(window, view) {
        val controller = window?.let { WindowCompat.getInsetsController(it, view) }
        val before = controller?.isAppearanceLightStatusBars
        controller?.isAppearanceLightStatusBars = false
        onDispose { if (before != null) controller.isAppearanceLightStatusBars = before }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

private fun hasCameraPermission(context: Context): Boolean =
    ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

private fun appSettings(context: Context): Intent =
    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

/** Why the camera can't show a picture, if it can't; null while it works. */
private enum class CameraProblem { NONE_FOUND, IN_USE, DISABLED, DO_NOT_DISTURB, FAILED }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LiveScan(
    viewModel: ScanViewModel,
    engine: ScanEngineState,
    onOpenReview: () -> Unit,
    onOpenLab: (() -> Unit)?,
    onOpenCollections: () -> Unit,
    onOpenSet: (setId: String) -> Unit,
    onOpenCard: (String, String) -> Unit,
    onOpenSearch: () -> Unit,
    onOpenLanguages: () -> Unit,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val frame by viewModel.viewfinder.collectAsStateWithLifecycle()
    val paused by viewModel.paused.collectAsStateWithLifecycle()
    val tray by viewModel.tray.collectAsStateWithLifecycle()
    val priceSource by viewModel.priceSource.collectAsStateWithLifecycle()
    var problem by remember { mutableStateOf<CameraProblem?>(null) }
    // The hit on screen, once its copy is saved: its price and whether it was wanted (#162).
    // After Undo the decider still ignores the same physical card. Stop announcing a save that was undone.
    val undone = tray.removed != null && frame.card?.key == tray.removed?.key &&
        (frame.hint == ScanHint.DONE || frame.hint == ScanHint.QUEUED)
    val viewfinder = if (undone) frame.copy(hint = ScanHint.LOOKING, outline = null) else frame
    val hit = hitFor(tray.latest, viewfinder.decision)
    val halo = valueHalo(hit, viewfinder.hint, priceSource)

    val controller = remember {
        val fourThree = AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY
        LifecycleCameraController(context).apply {
            setEnabledUseCases(CameraController.IMAGE_ANALYSIS)
            previewResolutionSelector = ResolutionSelector.Builder().setAspectRatioStrategy(fourThree).build()
            imageAnalysisResolutionSelector = ResolutionSelector.Builder()
                .setAspectRatioStrategy(fourThree)
                .setResolutionStrategy(
                    ResolutionStrategy(Size(1280, 960), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER),
                )
                .build()
            // While a frame is analysed newer ones replace each other: the decision is always about the card
            // in view now, never about a backlog.
            imageAnalysisBackpressureStrategy = ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST
            imageAnalysisOutputImageFormat = ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888
            setImageAnalysisAnalyzer(viewModel.worker, viewModel::analyze)
            // A tap refocuses on the guide's centre, not where the finger lands; the zoom is set for the guide (#197).
            isTapToFocusEnabled = false
            isPinchToZoomEnabled = false
        }
    }
    DisposableEffect(lifecycleOwner) {
        controller.bindToLifecycle(lifecycleOwner)
        onDispose { controller.unbind() }
    }
    val cameraInfo = CameraProblemWatcher(controller, lifecycleOwner) { problem = it }
    // The light as the camera reports it, not as last tapped: a failed or refused request never reads "Light off" (#250).
    var torch by remember { mutableStateOf(false) }
    DisposableEffect(cameraInfo, lifecycleOwner) {
        val info = cameraInfo ?: return@DisposableEffect onDispose {}
        val observer = Observer<Int> { torch = it == TorchState.ON }
        info.torchState.observe(lifecycleOwner, observer)
        onDispose { info.torchState.removeObserver(observer) }
    }
    val hasFlash = cameraInfo?.hasFlashUnit() == true
    GuideCamera(controller, cameraInfo, lifecycleOwner)
    var focusTaps by remember { mutableIntStateOf(0) }

    val target by viewModel.target.collectAsStateWithLifecycle()
    var panel by rememberSaveable { mutableStateOf<ScanPanel?>(null) }
    var editing by rememberSaveable { mutableStateOf<Long?>(null) }
    // A sheet is a temporary interruption. Keep both the user's own pause and the last confirmed card.
    val covered = panel != null || editing != null
    DisposableEffect(viewModel, covered) {
        viewModel.setCovered(covered)
        onDispose { if (!covered) viewModel.setCovered(true) }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = maxWidth > maxHeight && maxWidth >= 550.dp
        val dock: @Composable (Modifier) -> Unit = { modifier ->
            ScanSessionDock(
                tray, toReview = viewModel.reviewCount.collectAsStateWithLifecycle().value,
                priceSource, introSeen = viewModel.introSeen.collectAsStateWithLifecycle().value,
                onSession = { panel = ScanPanel.SESSION }, onReview = onOpenReview,
                onOpenCard = onOpenCard, onChange = { editing = it.copyId }, onUndo = viewModel::undo,
                modifier = modifier,
            )
        }
        val camera: @Composable (Modifier) -> Unit = { modifier ->
            Column(modifier) {
                ScanToolbar(
                    target?.name, onOpenCollections, onTarget = { panel = ScanPanel.TARGET },
                    onOptions = { panel = ScanPanel.OPTIONS }, torch = torch,
                    onLight = if (hasFlash && problem == null) ({ controller.enableTorch(!torch) }) else null,
                )
                Box(Modifier.weight(1f).fillMaxWidth().clipToBounds()) {
                    val cameraGround = LumifoilTheme.colors.camera.background.toArgb()
                    AndroidView(
                        factory = {
                            PreviewView(it).apply {
                                // The letterbox in the camera's ground, not black: no bands against the strips (#218).
                                setBackgroundColor(cameraGround)
                                // TextureView: a SurfaceView would draw outside the clipped box over the tray.
                                implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                                // Fit: the whole analysed frame is visible, so guide and outline line up with it.
                                scaleType = PreviewView.ScaleType.FIT_CENTER
                                this.controller = controller
                            }
                        },
                        modifier = Modifier.fillMaxSize(),
                    )
                    if (viewfinder.frameWidth > 0) {
                        FrameOverlay(
                            frameWidth = viewfinder.frameWidth,
                            frameHeight = viewfinder.frameHeight,
                            guide = ScanGuide.forFrame(viewfinder.frameWidth, viewfinder.frameHeight).box,
                            // A paused camera shows no live outline: nothing is being read.
                            outline = viewfinder.outline.takeIf { !paused },
                            outlineColor = outlineColor(viewfinder.hint, LumifoilTheme.colors.camera),
                            halo = { halo.value },
                            scanner = true,
                        )
                    }
                    // Over the picture, under the buttons: a tap anywhere refocuses on the guide (#197). TalkBack gets the
                    // same as a named action, since the hint under the picture tells everyone to tap it (#218), and a
                    // keyboard or D-pad can focus and press it too (#250). No ripple: the focus cue answers the tap.
                    val refocusLabel = stringResource(R.string.scan_refocus)
                    Box(
                        Modifier
                            .fillMaxSize()
                            // Inside the edge: the preview clips anything drawn outside it (#250).
                            .focusRing(RectangleShape, gap = (-4).dp)
                            .clickable(interactionSource = null, indication = null, role = Role.Button) {
                                controller.focusOnGuide()
                                focusTaps++
                            }
                            .semantics { contentDescription = refocusLabel },
                    )
                    FocusCue(focusTaps, Modifier.align(Alignment.Center))
                    if (paused || problem != null) {
                        ScanInterruption(problem?.let { problemText(it) } ?: R.string.scan_paused_notice)
                    }
                }
                ScanStatus(engine, viewfinder, hit, priceSource, paused, problem != null, undone) { viewModel.setPaused(!paused) }
            }
        }
        if (wide) {
            val sideWidth = (maxWidth * 0.44f).coerceIn(288.dp, 420.dp)
            Row(Modifier.fillMaxSize()) {
                camera(Modifier.weight(1f).fillMaxHeight().navigationBarsPadding())
                dock(Modifier.width(sideWidth).fillMaxHeight())
            }
        } else {
            val dockMax = maxHeight * 0.42f
            Column(Modifier.fillMaxSize()) {
                camera(Modifier.weight(1f).fillMaxWidth())
                dock(Modifier.heightIn(max = dockMax))
            }
        }
    }
    ScanFeedback(viewModel, tray, priceSource)
    val selected = editing?.let { id -> tray.history.filterIsInstance<LastScan.Added>().find { it.copyId == id } }
    // An edit opened from the list returns to the list. An edit opened from the dock returns to the camera.
    if (editing != null && selected == null) LaunchedEffect(editing) { editing = null }
    if (panel != null || selected != null) androidx.compose.runtime.key(selected?.copyId) {
        val close = { if (editing != null) editing = null else panel = null }
        ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            if (selected != null) {
                VariantSheet(selected, onChoose = { viewModel.chooseVariant(selected.copyId, it) }, onDone = close)
            } else when (panel) {
                ScanPanel.TARGET -> ScanTargetSheet(
                    collections = viewModel.collections.collectAsStateWithLifecycle().value,
                    chosenId = target?.id,
                    onChoose = { viewModel.chooseTarget(it); panel = null },
                )
                ScanPanel.OPTIONS -> ScanOptions(
                    onSearch = { panel = null; onOpenSearch() },
                    onLanguages = { panel = null; onOpenLanguages() },
                    onLab = onOpenLab?.let { open -> { panel = null; open() } },
                )
                ScanPanel.SESSION -> ScanSessionSheet(
                    tray, priceSource, onOpenCard, onOpenReview,
                    onChange = { editing = it.copyId }, onReceipt = { panel = ScanPanel.RECEIPT },
                ) {
                    val firstGoal by viewModel.firstGoal.collectAsStateWithLifecycle()
                    val milestone by viewModel.milestone.collectAsStateWithLifecycle()
                    Column(verticalArrangement = Arrangement.spacedBy(Spacing.sm)) {
                        JoinedText(sessionCount(tray), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface)
                        sessionValue(tray.value(priceSource), tray.priceDate(priceSource))?.let {
                            JoinedText(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        firstGoal?.let { FirstGoalCard(it, onOpenCollections) }
                        milestone?.let { MilestoneCard(it, onOpenSet = { onOpenSet(it.set.id) }) }
                    }
                }
                ScanPanel.RECEIPT -> {
                    val current = viewModel.receipt.collectAsStateWithLifecycle().value
                    when {
                        current == null -> LinearProgressIndicator(Modifier.fillMaxWidth())
                        current.isEmpty -> Text(
                            stringResource(R.string.receipt_empty),
                            Modifier.padding(horizontal = Spacing.gutter).padding(bottom = Spacing.xl),
                            style = MaterialTheme.typography.bodyMedium,
                        )
                        else -> SessionReceiptSheet(current, today = LocalDate.now(), onDone = close)
                    }
                }
                null -> Unit
            }
        }
    }
}

private enum class ScanPanel { TARGET, OPTIONS, SESSION, RECEIPT }

/**
 * The brief halo of a valuable hit (#168): in, a short hold, out, about 1.2 s, once per decision. It never holds up
 * anything: the next decision or the card leaving the frame stops it at once, and a card that moves and settles again
 * doesn't replay it. A price that arrives after the card was added still plays it, while the card is in view. With
 * animations off there is no halo; the hint text and the haptic carry the reveal.
 */
@Composable
private fun valueHalo(hit: LastScan.Added?, hint: ScanHint, priceSource: PriceSource): Animatable<Float, *> {
    val reducedMotion = rememberReducedMotion()
    val halo = remember { Animatable(0f) }
    var played by remember { mutableLongStateOf(0L) }
    val decision = hit?.decision?.takeIf { showsValueHalo(hit, hint, priceSource, reducedMotion) }
    LaunchedEffect(decision) {
        if (decision == null || decision == played) {
            halo.snapTo(0f)
            return@LaunchedEffect
        }
        played = decision
        halo.snapTo(0f)
        halo.animateTo(1f, tween(HALO_IN_MS))
        halo.animateTo(0f, tween(HALO_OUT_MS, delayMillis = HALO_HOLD_MS))
    }
    return halo
}

private const val HALO_IN_MS = 150
private const val HALO_HOLD_MS = 450
private const val HALO_OUT_MS = 600

/** The gap between the two pulses of a valuable hit's haptic: one felt rhythm, not two separate buzzes. */
private const val DOUBLE_PULSE_GAP_MS = 110L

/**
 * Reports camera errors (another app holds the camera, a policy or privacy switch turned it off, no camera, a
 * failure) from CameraX's camera state; null again once the camera opens.
 */
@Composable
private fun CameraProblemWatcher(
    controller: LifecycleCameraController,
    lifecycleOwner: LifecycleOwner,
    onProblem: (CameraProblem?) -> Unit,
): CameraInfo? {
    val context = LocalContext.current
    var cameraInfo by remember { mutableStateOf<CameraInfo?>(null) }
    LaunchedEffect(controller) {
        val ready = suspendCancellableCoroutine { cont ->
            val future = controller.initializationFuture
            future.addListener({ cont.resume(runCatching { future.get() }.isSuccess) }, ContextCompat.getMainExecutor(context))
        }
        if (!ready) {
            onProblem(CameraProblem.FAILED)
            return@LaunchedEffect
        }
        if (!controller.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) {
            onProblem(CameraProblem.NONE_FOUND)
            return@LaunchedEffect
        }
        // The camera info appears once the controller has bound the camera.
        repeat(50) {
            controller.cameraInfo?.let { cameraInfo = it; return@LaunchedEffect }
            delay(100)
        }
    }
    val info = cameraInfo
    DisposableEffect(info, lifecycleOwner) {
        if (info == null) return@DisposableEffect onDispose {}
        val observer = Observer<CameraState> { state -> onProblem(state.error?.let { problemOf(it.code) }) }
        info.cameraState.observe(lifecycleOwner, observer)
        onDispose { info.cameraState.removeObserver(observer) }
    }
    return info
}

/**
 * A ring at the guide's centre after a tap (#197): the camera heard it and is focusing there. Fades out; with
 * reduced motion it shows briefly and goes. The Lab shows it too.
 */
@Composable
internal fun FocusCue(taps: Int, modifier: Modifier) {
    val alpha = remember { Animatable(0f) }
    val reducedMotion = rememberReducedMotion()
    LaunchedEffect(taps) {
        if (taps == 0) return@LaunchedEffect
        alpha.snapTo(1f)
        if (reducedMotion) {
            delay(FOCUS_CUE_MS.toLong())
            alpha.snapTo(0f)
        } else {
            alpha.animateTo(0f, tween(FOCUS_CUE_MS, delayMillis = FOCUS_CUE_HOLD_MS))
        }
    }
    val color = LumifoilTheme.colors.camera.content
    Canvas(modifier.size(64.dp)) {
        drawCircle(color.copy(alpha = alpha.value), style = Stroke(2.dp.toPx()))
    }
}

private const val FOCUS_CUE_HOLD_MS = 300
private const val FOCUS_CUE_MS = 600

private fun problemOf(code: Int): CameraProblem = when (code) {
    CameraState.ERROR_CAMERA_IN_USE, CameraState.ERROR_MAX_CAMERAS_IN_USE -> CameraProblem.IN_USE
    CameraState.ERROR_CAMERA_DISABLED -> CameraProblem.DISABLED
    CameraState.ERROR_DO_NOT_DISTURB_MODE_ENABLED -> CameraProblem.DO_NOT_DISTURB
    else -> CameraProblem.FAILED
}

private fun problemText(problem: CameraProblem): Int = when (problem) {
    CameraProblem.NONE_FOUND -> R.string.scan_camera_none
    CameraProblem.IN_USE -> R.string.scan_camera_in_use
    CameraProblem.DISABLED -> R.string.scan_camera_disabled
    CameraProblem.DO_NOT_DISTURB -> R.string.scan_camera_dnd
    CameraProblem.FAILED -> R.string.scan_camera_failed
}

@Composable
private fun ScanFeedback(viewModel: ScanViewModel, tray: ScanTray, priceSource: PriceSource) {
    val haptics = LocalHapticFeedback.current
    // Only a new decision buzzes (or a price that makes the hit on screen valuable); Undo and coming back to the screen
    // don't. Each kind of hit has its own feel, so the hand can tell them apart without looking (#161, #162, #168).
    // Read only in the effect, so keeping it here recomposes nothing.
    var felt by remember { mutableStateOf(tray) }
    LaunchedEffect(tray) {
        val onScreen = hitFor(tray.latest, viewModel.viewfinder.value.decision) != null
        val feel = hapticBetween(felt, tray, priceSource, hitOnScreen = onScreen)
        felt = tray
        when (feel) {
            null -> Unit
            HitFeel.QUEUED -> haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
            HitFeel.WISHLIST -> haptics.performHapticFeedback(HapticFeedbackType.LongPress)
            HitFeel.ADDED -> haptics.performHapticFeedback(HapticFeedbackType.Confirm)
            // Two quick confirms. The next change of the tray cancels the second one rather than waiting for it.
            HitFeel.VALUABLE -> {
                haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                delay(DOUBLE_PULSE_GAP_MS)
                haptics.performHapticFeedback(HapticFeedbackType.Confirm)
            }
        }
    }
    // A set milestone (#169) gets its own, stronger feel, once per milestone.
    val milestoneNow by viewModel.milestone.collectAsStateWithLifecycle()
    var feltMilestone by remember { mutableStateOf(milestoneNow) }
    LaunchedEffect(milestoneNow) {
        if (milestoneNow != null && milestoneNow != feltMilestone) haptics.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate)
        feltMilestone = milestoneNow
    }
}

/**
 * "€48.20" for the session's added cards in the main market (#162), with "· 2 without a EUR price" when some have
 * none there. With no price at all it says only "3 without a EUR price", never €0.00; null before anything was added.
 */
@Composable
private fun sessionValue(value: CollectionValue, date: Instant?): List<String>? {
    val unpriced = value.unpricedCopies.takeIf { it > 0 }?.let {
        pluralStringResource(R.plurals.scan_session_unpriced, it, it, value.currency)
    }
    // Nothing priced yet (offline, or only cards this market doesn't price): still say how many have no price.
    if (value.pricedCopies == 0) return unpriced?.let { listOf(it) }
    // Its market and date, as every other total says them: "€48.20 · Cardmarket trend, all languages, oldest price
    // Nov 24, 2026" (#250). The date is the oldest of the session's priced copies.
    val day = date?.let { formatDate(it.atZone(ZoneId.systemDefault()).toLocalDate()).replace(' ', '\u00A0') }
    val dated = day?.let { if (value.pricedCopies > 1) stringResource(R.string.price_oldest_short, it) else it }
    val basis = listOfNotNull(stringResource(value.source.valueBasisName()), dated).joinToString(", ")
    return listOfNotNull(Money.format(value.amountMinor, value.currency), basis, unpriced)
}

/**
 * A set milestone this session reached (#169): "50 % of 151 (EN)", or "151 (EN) complete" with the certificate a tap
 * away on the set screen. Calm like the first goal: a tinted card and a haptic, no confetti.
 */
@Composable
private fun MilestoneCard(milestone: Milestone, onOpenSet: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val setLabel = milestoneSetLabel(milestone)
    Column(
        Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .background(colors.secondaryContainer)
            .padding(horizontal = Spacing.md, vertical = Spacing.sm)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalArrangement = Arrangement.spacedBy(Spacing.xs),
    ) {
        Text(
            if (milestone.complete) {
                stringResource(R.string.milestone_complete, setLabel)
            } else {
                stringResource(R.string.milestone_reached, milestone.level, setLabel)
            },
            style = MaterialTheme.typography.titleSmall,
            color = colors.onSurface,
        )
        Text(
            stringResource(R.string.set_share_progress, milestone.progress.base, milestone.progress.printedTotal),
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
        )
        TextAction(
            stringResource(if (milestone.complete) R.string.milestone_certificate else R.string.milestone_open_set),
            onClick = onOpenSet,
        )
    }
}

/** "151 (EN)": the set and the language its milestone counts. */
internal fun milestoneSetLabel(milestone: Milestone): String = "${milestone.set.name} (${milestone.language.uppercase()})"

/**
 * The first-run goal (#174): "First goal: 3 of 10 cards" with a thin bar while it runs, then what the first cards are
 * worth and the way to see them. Calm like the rest of the tray (ADR 0014): no confetti, the number is the reward.
 */
@Composable
private fun FirstGoalCard(goal: FirstGoal.State, onOpenCollections: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .background(colors.secondaryContainer)
            .padding(horizontal = Spacing.md, vertical = Spacing.sm)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalArrangement = Arrangement.spacedBy(Spacing.xs),
    ) {
        when (goal) {
            is FirstGoal.State.Progress -> {
                Text(
                    stringResource(R.string.first_goal_progress, goal.cards, FirstGoal.TARGET),
                    style = MaterialTheme.typography.titleSmall,
                    color = colors.onSurface,
                )
                Text(stringResource(R.string.first_goal_hint), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                LinearProgressIndicator(
                    progress = { (goal.cards.toFloat() / FirstGoal.TARGET).coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().padding(top = Spacing.xxs),
                    color = colors.primary,
                    trackColor = colors.surface,
                    drawStopIndicator = {},
                )
            }
            is FirstGoal.State.Reached -> {
                Text(
                    stringResource(R.string.first_goal_reached, FirstGoal.TARGET),
                    style = MaterialTheme.typography.titleSmall,
                    color = colors.onSurface,
                )
                val value = goal.value
                Text(
                    if (value.pricedCopies > 0) {
                        stringResource(R.string.first_goal_value, Money.format(value.amountMinor, value.currency))
                    } else {
                        stringResource(R.string.first_goal_no_price)
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurface,
                )
                TextAction(stringResource(R.string.first_goal_open), onClick = onOpenCollections)
            }
        }
    }
}

/** "37 added this session · 3 need checking" (#161): added and queued cards apart, the queued part only when any. */
@Composable
private fun sessionCount(tray: ScanTray): List<String> = listOfNotNull(
    pluralStringResource(R.plurals.scan_session_added, tray.added, tray.added),
    if (tray.queued == 0) null else pluralStringResource(R.plurals.scan_session_queued, tray.queued, tray.queued),
)

/**
 * Where scans go besides All Cards: All cards only, or one custom collection. The choice is kept (also after a
 * restart) until the user changes it or deletes that collection.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ScanTargetSheet(collections: List<CollectionSummary>, chosenId: Long?, onChoose: (Long?) -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Spacing.gutter)
            .padding(bottom = Spacing.xl),
        verticalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        Text(
            stringResource(R.string.scan_target_title),
            Modifier.semantics { heading() },
            style = MaterialTheme.typography.titleLarge,
        )
        Text(
            stringResource(if (collections.isEmpty()) R.string.scan_target_none else R.string.scan_target_hint),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        FlowRow(horizontalArrangement = Arrangement.spacedBy(Spacing.sm)) {
            ChoiceChip(
                selected = chosenId == null,
                onClick = { onChoose(null) },
                label = stringResource(R.string.collections_only_all_cards),
            )
            collections.forEach { collection ->
                ChoiceChip(
                    selected = collection.id == chosenId,
                    onClick = { onChoose(collection.id) },
                    label = collection.name,
                )
            }
        }
    }
}

/** Finish, edition and condition of the latest added copy, as the user's choice. Saved at once. */
@Composable
private fun VariantSheet(added: LastScan.Added, onChoose: (CopyVariant) -> Unit, onDone: () -> Unit) {
    val v = added.variant
    Column(
        Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = Spacing.gutter)
            .padding(bottom = Spacing.xl),
        verticalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        Text(
            cardTitle(added.card),
            Modifier.semantics { heading() },
            style = MaterialTheme.typography.titleLarge,
        )
        Text(
            stringResource(R.string.variant_not_detected),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        VariantChoices(
            finishes = finishOrder(added.card.printings),
            finish = v.finish,
            edition = v.edition,
            condition = v.condition,
            finishChosen = v.finishChosen,
            editionChosen = v.editionChosen,
            conditionChosen = v.conditionChosen,
            onFinish = { onChoose(v.withFinish(it)) },
            onEdition = { onChoose(v.withEdition(it)) },
            onCondition = { onChoose(v.withCondition(it)) },
        )
        PrimaryButton(stringResource(R.string.scan_variant_done), onDone, Modifier.fillMaxWidth().padding(top = Spacing.md))
    }
}

/** "006/165 Charizard ex" for messages and TalkBack. */
internal fun cardTitle(card: RefCard): String = "${numberWithTotal(card.localId, card.official)} ${card.name}"

/** Short reason for the tray ("Saved for review: …"). */
fun reasonText(reason: ReviewReason): Int = when (reason) {
    ReviewReason.NUMBER_NOT_READ -> R.string.review_reason_number_not_read
    ReviewReason.NUMBER_DIFFERS -> R.string.review_reason_number_differs
    ReviewReason.SIMILAR_CARDS -> R.string.review_reason_similar_cards
    ReviewReason.CHECK_VARIANT -> R.string.review_reason_check_variant
}

/** "German" for `de`, in the device language. */
fun languageName(lang: String): String =
    Locale.forLanguageTag(lang).getDisplayLanguage(Locale.getDefault()).ifEmpty { lang.uppercase(Locale.ROOT) }

internal fun outlineColor(hint: ScanHint, camera: CameraColors): Color = when (hint) {
    ScanHint.DONE -> camera.done
    ScanHint.READING -> camera.reading
    ScanHint.QUEUED -> camera.warning
    else -> camera.faint
}
