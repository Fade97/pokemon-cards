// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.scan

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.ui.collections.FoilarkCardBack
import de.fabianduerkop.cardindex.ui.components.DemoBrandWidth
import de.fabianduerkop.cardindex.ui.components.DemoHeaderHeight
import de.fabianduerkop.cardindex.ui.components.LocalVideoDemo
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.components.numberWithTotal
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing

/** The same target and exit controls stay in reach throughout a batch, away from the card number. */
@Composable
internal fun ScanToolbar(
    target: String?,
    onClose: () -> Unit,
    onTarget: () -> Unit,
    onOptions: () -> Unit,
    torch: Boolean,
    onLight: (() -> Unit)?,
) {
    val camera = LumifoilTheme.colors.camera
    val name = target ?: stringResource(R.string.collections_all_cards)
    val label = stringResource(R.string.scan_target_description, name)
    val demo = LocalVideoDemo.current
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // Keep a full touch target for the binder even on a narrow phone with a torch button.
        val controls = if (onLight == null) 2 else 3
        val remaining = maxWidth - DemoBrandWidth - Spacing.md - (Spacing.touchTarget + Spacing.sm) * controls
        val stack = demo && remaining < Spacing.touchTarget
        val compact = demo && !stack && remaining < 112.dp
        val toolbar = if (demo) {
            Modifier.padding(start = if (stack) Spacing.md else DemoBrandWidth, end = Spacing.md,
                top = if (stack) DemoHeaderHeight else 0.dp).heightIn(min = if (stack) 56.dp else DemoHeaderHeight)
        } else Modifier.padding(horizontal = Spacing.md, vertical = Spacing.xs)
        Row(
            Modifier.fillMaxWidth().then(toolbar),
            horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (!demo) CameraAction(R.drawable.ic_close, R.string.action_close, onClose)
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                if (compact) {
                    Box(
                        Modifier.size(Spacing.touchTarget).focusRing(CircleShape).clip(CircleShape)
                            .background(camera.chip).clickable(role = Role.Button, onClick = onTarget),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(painterResource(R.drawable.ic_binder), label, tint = camera.reading)
                    }
                } else Row(
                    Modifier.focusRing(CircleShape).clip(CircleShape).background(camera.chip)
                        .clickable(role = Role.Button, onClick = onTarget)
                        .clearAndSetSemantics { contentDescription = label }
                        .heightIn(min = Spacing.touchTarget).padding(horizontal = Spacing.md),
                    horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(painterResource(R.drawable.ic_binder), null, Modifier.size(20.dp), tint = camera.reading)
                    Text(
                        name, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleSmall,
                        color = camera.content, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                    Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.size(18.dp), tint = camera.content)
                }
            }
            if (onLight != null) CameraAction(R.drawable.ic_flash, if (torch) R.string.scan_light_off else R.string.scan_light, onLight, torch)
            CameraAction(R.drawable.ic_more, R.string.scan_options, onOptions)
            if (demo) CameraAction(R.drawable.ic_close, R.string.action_close, onClose)
        }
    }
}

@Composable
private fun CameraAction(icon: Int, label: Int, onClick: () -> Unit, active: Boolean = false) {
    val camera = LumifoilTheme.colors.camera
    Box(
        Modifier.size(Spacing.touchTarget).focusRing(CircleShape).clip(CircleShape)
            .background(if (active) camera.reading else camera.chip).clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(icon), stringResource(label), tint = if (active) camera.background else camera.content)
    }
}

@Composable
internal fun ScanOptions(onSearch: () -> Unit, onLanguages: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = Spacing.gutter).padding(bottom = Spacing.lg),
        verticalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        Text(stringResource(R.string.scan_options), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge)
        TextAction(stringResource(R.string.wishlist_find), onSearch, alignToText = true)
        TextAction(stringResource(R.string.settings_languages), onLanguages, alignToText = true)
    }
}

/** Short, stable-height feedback below the preview. The dock holds the full last result until the next scan. */
@Composable
internal fun ScanStatus(
    engine: ScanEngineState,
    viewfinder: Viewfinder,
    hit: LastScan.Added?,
    priceSource: PriceSource,
    paused: Boolean,
    unavailable: Boolean,
    undone: Boolean,
    onToggle: () -> Unit,
) {
    val camera = LumifoilTheme.colors.camera
    val hint = viewfinder.hint
    val ready = engine !is ScanEngineState.Loading && viewfinder.frameWidth > 0
    val card = viewfinder.card
    val done = hit?.takeIf { hint == ScanHint.DONE }
    val valuable = done?.isValuable(priceSource) == true
    val message = when {
        unavailable -> R.string.scan_camera_off
        paused -> R.string.scan_paused
        !ready -> R.string.scan_starting
        undone -> R.string.scan_ready
        hint == ScanHint.HOLD_STILL -> R.string.scan_hint_hold_still
        hint == ScanHint.UNKNOWN -> R.string.scan_hint_unknown
        hint == ScanHint.READING -> R.string.scan_hint_reading
        hint == ScanHint.QUEUED -> R.string.scan_hint_queued
        done?.wishlistFound == true && valuable -> R.string.scan_hint_wishlist_valuable
        done?.wishlistFound == true -> R.string.scan_hint_wishlist
        valuable -> R.string.scan_hint_valuable
        hint == ScanHint.DONE -> R.string.scan_hint_added
        else -> R.string.scan_hint_looking
    }
    val line = if (valuable) {
        val threshold = HitReveal.threshold(priceSource)
        stringResource(message, Money.formatWhole(threshold.amountMinor, threshold.currency))
    } else stringResource(message)
    val live = ready && !paused && !unavailable
    val marker = when {
        !live -> camera.muted
        hint == ScanHint.QUEUED || hint == ScanHint.UNKNOWN -> camera.warning
        hint == ScanHint.READING || hint == ScanHint.HOLD_STILL -> camera.reading
        else -> camera.live
    }
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.gutter, vertical = Spacing.sm),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.md),
    ) {
        Box(Modifier.size(9.dp).background(marker, CircleShape))
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
            if (live && hint == ScanHint.READING && card != null) {
                Text(numberWithTotal(card.localId, card.official), style = MaterialTheme.typography.titleMedium, color = camera.reading)
            } else if (live && hint == ScanHint.LOOKING) {
                Text(stringResource(R.string.scan_live), style = MaterialTheme.typography.labelMedium, color = camera.live)
            }
            Text(line, color = camera.content, style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Row(
            Modifier.focusRing(CircleShape).clip(CircleShape).background(if (paused) camera.reading else camera.content)
                .clickable(role = Role.Button, onClick = onToggle).heightIn(min = Spacing.touchTarget)
                .padding(horizontal = Spacing.md),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
        ) {
            Icon(painterResource(if (paused) R.drawable.ic_play else R.drawable.ic_pause), null, Modifier.size(18.dp), tint = camera.background)
            Text(stringResource(if (paused) R.string.scan_resume else R.string.scan_pause), style = MaterialTheme.typography.labelLarge, color = camera.background)
        }
    }
}

@Composable
internal fun ScanInterruption(message: Int) {
    val camera = LumifoilTheme.colors.camera
    Box(Modifier.fillMaxSize().background(camera.scrim), contentAlignment = Alignment.Center) {
        Text(
            stringResource(message), Modifier.widthIn(max = 320.dp).verticalScroll(rememberScrollState()).padding(Spacing.lg),
            style = MaterialTheme.typography.titleMedium, color = camera.content, textAlign = TextAlign.Center,
        )
    }
}

/** Permission, pack setup and model errors all offer manual lookup and a way back. */
@Composable
internal fun ScanMessage(onClose: () -> Unit, onSearch: () -> Unit, content: @Composable () -> Unit) {
    val camera = LumifoilTheme.colors.camera
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val artHeight = (maxHeight * 0.48f).coerceIn(144.dp, 428.dp)
        val sheetHeight = (maxHeight - artHeight).coerceAtLeast(0.dp)
        val width = minOf(artHeight * 0.42f, maxWidth * 0.40f)
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            Box(
                Modifier.fillMaxWidth().height(artHeight)
                    .background(Brush.radialGradient(listOf(camera.reading.copy(alpha = 0.21f), camera.background))),
                contentAlignment = Alignment.Center,
            ) {
                val shape = MaterialTheme.shapes.small
                Box(Modifier.clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
                    for (side in listOf(-1, 1)) {
                        FoilarkCardBack(Modifier.offset(x = width * (side * 0.38f), y = width * 0.07f)
                            .rotate(side * 14f).width(width * 0.88f).shadow(10.dp, shape))
                    }
                    FoilarkCardBack(Modifier.width(width).shadow(14.dp, shape))
                    Canvas(Modifier.size(width + 24.dp, width * (88f / 63f) + 24.dp)) {
                        drawScanCorners(Rect(Offset.Zero, size), camera.content)
                        drawLine(camera.reading, Offset(-12.dp.toPx(), center.y), Offset(size.width + 12.dp.toPx(), center.y), 3.dp.toPx())
                    }
                }
            }
            Surface(
                Modifier.fillMaxWidth().heightIn(min = sheetHeight),
                color = MaterialTheme.colorScheme.surface,
                shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp),
            ) {
                Column(
                    Modifier.widthIn(max = 520.dp).navigationBarsPadding().padding(Spacing.lg),
                    verticalArrangement = Arrangement.spacedBy(Spacing.md),
                ) {
                    Text(stringResource(R.string.scan_batch), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineMedium)
                    Text(stringResource(R.string.scan_automatic), style = MaterialTheme.typography.bodyLarge)
                    content()
                    TextAction(stringResource(R.string.wishlist_find), onSearch, Modifier.align(Alignment.CenterHorizontally))
                }
            }
        }
        val position = if (LocalVideoDemo.current) Alignment.TopEnd else Alignment.TopStart
        Box(Modifier.align(position).padding(Spacing.md)) { CameraAction(R.drawable.ic_close, R.string.action_close, onClose) }
    }
}
