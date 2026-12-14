// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.theme

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color

/** Sunprint paper, plum ink and coral. Use darker tones of the accent for small text. */
internal object SunprintLight {
    val Paper = Color(0xFFFFFCF8)
    val Lowest = Color(0xFFFFFFFF)
    val Low = Color(0xFFFAF5F1)
    val Raised = Color(0xFFF3EDE9)
    val High = Color(0xFFEFE6E1)
    val Highest = Color(0xFFE8DDD8)
    val Ink = Color(0xFF281E29)
    val Sub = Color(0xFF695E65)
    val Outline = Color(0xFF88797F)
    val Line = Color(0xFFE9E2DD)
    val Selection = Color(0xFFFFE1D8)
    val OnSelection = Color(0xFF522018)
    val Mark = Color(0xFFFF7154)
    val Accent = Color(0xFFAE3923)
    val Amber = Color(0xFF80500D)
    val AmberContainer = Color(0xFFF8EBD5)
    val OnAmberContainer = Color(0xFF5A3A06)
    val Good = Color(0xFF076C50)
}

internal object SunprintDark {
    val Paper = Color(0xFF241E28)
    val Lowest = Color(0xFF19141D)
    val Low = Color(0xFF2C242F)
    val Raised = Color(0xFF382E3A)
    val High = Color(0xFF413544)
    val Highest = Color(0xFF4A3E4C)
    val Bright = Color(0xFF554859)
    val Ink = Color(0xFFFFF5EE)
    val Sub = Color(0xFFC9BCC6)
    val Outline = Color(0xFFA492A2)
    val Line = Color(0xFF514353)
    val Selection = Color(0xFF5C332F)
    val OnSelection = Color(0xFFFFE4DB)
    val Mark = Color(0xFFFF856A)
    val Accent = Color(0xFFFFAC98)
    val Amber = Color(0xFFE9BE78)
    val AmberContainer = Color(0xFF4F3A12)
    val OnAmberContainer = Color(0xFFFADDAD)
    val Good = Color(0xFF71DFAD)
}

internal val LightColors: ColorScheme = lightColorScheme(
    primary = SunprintLight.Ink,
    onPrimary = SunprintLight.Paper,
    primaryContainer = SunprintLight.Selection,
    onPrimaryContainer = SunprintLight.OnSelection,
    inversePrimary = SunprintDark.Ink,
    secondary = SunprintLight.Accent,
    onSecondary = Color.White,
    secondaryContainer = SunprintLight.Selection, // navigation indicator
    onSecondaryContainer = SunprintLight.OnSelection,
    tertiary = SunprintLight.Amber,
    onTertiary = Color.White,
    tertiaryContainer = SunprintLight.AmberContainer,
    onTertiaryContainer = SunprintLight.OnAmberContainer,
    background = SunprintLight.Paper,
    onBackground = SunprintLight.Ink,
    surface = SunprintLight.Paper,
    onSurface = SunprintLight.Ink,
    surfaceVariant = SunprintLight.High,
    onSurfaceVariant = SunprintLight.Sub,
    surfaceTint = SunprintLight.Accent,
    inverseSurface = SunprintLight.Ink,
    inverseOnSurface = SunprintLight.Raised,
    error = Color(0xFFB3261E),
    onError = Color.White,
    errorContainer = Color(0xFFF9DEDC),
    onErrorContainer = Color(0xFF601410),
    outline = SunprintLight.Outline,
    outlineVariant = SunprintLight.Line,
    scrim = Color.Black,
    surfaceBright = SunprintLight.Lowest,
    surfaceDim = SunprintLight.Highest,
    surfaceContainerLowest = SunprintLight.Lowest,
    surfaceContainerLow = SunprintLight.Low,
    surfaceContainer = SunprintLight.Raised,
    surfaceContainerHigh = SunprintLight.High,
    surfaceContainerHighest = SunprintLight.Highest,
)

internal val DarkColors: ColorScheme = darkColorScheme(
    primary = SunprintDark.Ink,
    onPrimary = SunprintDark.Paper,
    primaryContainer = SunprintDark.Selection,
    onPrimaryContainer = SunprintDark.OnSelection,
    inversePrimary = SunprintLight.Ink,
    secondary = SunprintDark.Accent,
    onSecondary = SunprintDark.Paper,
    secondaryContainer = SunprintDark.Selection,
    onSecondaryContainer = SunprintDark.OnSelection,
    tertiary = SunprintDark.Amber,
    onTertiary = Color(0xFF422B00),
    tertiaryContainer = SunprintDark.AmberContainer,
    onTertiaryContainer = SunprintDark.OnAmberContainer,
    background = SunprintDark.Paper,
    onBackground = SunprintDark.Ink,
    surface = SunprintDark.Paper,
    onSurface = SunprintDark.Ink,
    surfaceVariant = SunprintDark.High,
    onSurfaceVariant = SunprintDark.Sub,
    surfaceTint = SunprintDark.Accent,
    inverseSurface = SunprintDark.Ink,
    inverseOnSurface = SunprintLight.Ink,
    error = Color(0xFFF2B8B5),
    onError = Color(0xFF601410),
    errorContainer = Color(0xFF5A2220), // muted, so an error box does not glare at night
    onErrorContainer = Color(0xFFF9DEDC),
    outline = SunprintDark.Outline,
    outlineVariant = SunprintDark.Line,
    scrim = Color.Black,
    surfaceBright = SunprintDark.Bright,
    surfaceDim = SunprintDark.Paper,
    surfaceContainerLowest = SunprintDark.Lowest,
    surfaceContainerLow = SunprintDark.Low,
    surfaceContainer = SunprintDark.Raised,
    surfaceContainerHigh = SunprintDark.High,
    surfaceContainerHighest = SunprintDark.Highest,
)
