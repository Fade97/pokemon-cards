// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.components

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.ui.theme.SunprintDark
import de.fabianduerkop.cardindex.ui.theme.SunprintLight
import de.fabianduerkop.cardindex.ui.theme.WordmarkStyle

internal val LocalVideoDemo = staticCompositionLocalOf { false }
internal val DemoHeaderHeight = 72.dp
internal val DemoBrandWidth = 144.dp

/** Center and right camera holes need not push the recording mark down. Protect a left-hand one. */
@Composable
internal fun demoBrandTop(): Dp {
    val top = WindowInsets.displayCutout.asPaddingValues().calculateTopPadding()
    val edge = with(LocalDensity.current) { DemoBrandWidth.roundToPx() }
    val cutout = ViewCompat.getRootWindowInsets(LocalView.current)?.displayCutout
    return if (cutout != null && cutout.boundingRects.none { it.top == 0 && it.left < edge && it.bottom <= cutout.safeInsetTop }) {
        0.dp
    } else top
}

/** The recording mark is fixed in dp, like the app icon. Text scaling must not push the scanner controls away. */
@Composable
internal fun DemoBrand(dark: Boolean, overArt: Boolean = false) {
    val density = LocalDensity.current
    val backdrop = if (overArt) {
        // Keep the stage's pale wash behind the type even while dark artwork scrolls underneath it.
        Modifier.fillMaxWidth().background(
            Brush.verticalGradient(
                0f to SunprintLight.Paper.copy(alpha = 0.9f),
                0.77f to SunprintLight.Paper.copy(alpha = 0.76f),
                1f to SunprintLight.Paper.copy(alpha = 0f),
            ),
        )
    } else Modifier
    Row(
        backdrop.padding(top = demoBrandTop()).height(DemoHeaderHeight).padding(start = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(
            painterResource(R.drawable.ic_foilark_mark), null, Modifier.size(42.dp),
            tint = if (dark) SunprintDark.Mark else SunprintLight.Mark,
        )
        Column {
            Text(
                stringResource(R.string.wordmark),
                style = WordmarkStyle,
                color = if (dark) SunprintDark.Ink else SunprintLight.Ink,
                fontSize = with(density) { 25.dp.toSp() },
                lineHeight = with(density) { 26.dp.toSp() },
            )
            Text(
                "free",
                style = WordmarkStyle,
                color = if (dark) SunprintDark.Accent else SunprintLight.Accent,
                fontSize = with(density) { 17.dp.toSp() },
                lineHeight = with(density) { 19.dp.toSp() },
            )
        }
    }
}

/** Dialogs have separate windows. A swipe can still reveal the system controls temporarily. */
@Composable
internal fun DemoSystemBars(dialog: Boolean = false) {
    val view = LocalView.current
    val window = if (dialog) (view.parent as? DialogWindowProvider)?.window else LocalActivity.current?.window
    if (window == null) return
    DisposableEffect(window, view) {
        val controller = WindowCompat.getInsetsController(window, view)
        val previous = controller.systemBarsBehavior
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
        onDispose {
            controller.systemBarsBehavior = previous
            if (!dialog) controller.show(WindowInsetsCompat.Type.systemBars())
        }
    }
}

/** Give tall sheets and dialogs a ceiling. Resolve LocalView inside their window, not in the caller. */
@Composable
internal fun demoModalModifier(): Modifier {
    if (!LocalVideoDemo.current) return Modifier
    // Reduce and shift the sheet's available area together. A height cap alone moves its bottom anchor up.
    val reserved = PaddingValues(top = demoBrandTop() + DemoHeaderHeight)
    return Modifier.composed {
        DemoSystemBars(dialog = true)
        Modifier.padding(reserved).consumeWindowInsets(reserved)
    }
}
