// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.Build
import androidx.annotation.DrawableRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.collections.CardDetail
import de.fabianduerkop.cardindex.data.images.ImageQuality
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.ui.components.CARD_ASPECT
import de.fabianduerkop.cardindex.ui.components.CardImage
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.EnergyColors
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing
import de.fabianduerkop.cardindex.ui.theme.SunprintLight
import kotlin.math.abs

/*
 * The Sunprint card stage (design/mockups/sunprint, `.stage`): the card's art standing on a mirrored, softly blurred
 * crop of itself that runs up behind the status bar, round floating tools, previous/next turns, a separate enlarge
 * button and the paper face whose rounded top edge overlaps the art.
 */

/** The art sits between the tools. Count the status bar toward the study's 55 dp top space. */
private fun artTop(inset: Dp) = maxOf(55.dp, inset + 12.dp)

/** Stage below the art, including the part the paper face overlaps (study: 34 px). */
private val BelowArt = 40.dp

/** Height of the face's rounded top edge drawn over the stage (study: radius 24, overlap 17). */
internal val FaceOverlap = 24.dp

/** The study's art width cap (`max-width:187px`). */
private val ArtMaxWidth = 187.dp

/** Floating tools and the enlarge button stay paper and ink in both themes, as in the study's night mode. */
private val ToolFill = SunprintLight.Paper.copy(alpha = 0.91f)
private val ToolInk = SunprintLight.Ink

/** The study's stage wash (`.stage:after`): light at the top for the status icons, a little shade at the bottom. */
private val WashTop = Color(0xA6FFF4F3)
private val WashBottom = Color(0x33382337)

/** The study's `saturate(1.13)` on the scenery. */
private val Saturate by lazy { ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(1.13f) }) }

/** Art width for a window: the study's 54 % and 187 dp cap, smaller on short windows and at large type. */
internal fun stageArtWidth(width: Dp, viewport: Dp, fontScale: Float): Dp =
    minOf(width * 0.54f, ArtMaxWidth, viewport * 0.22f).coerceAtLeast(120.dp) -
        24.dp * ((fontScale - 1f) / 0.5f).coerceIn(0f, 1f)

/** Full stage height for a top inset and art width, face overlap included. */
internal fun stageHeight(topInset: Dp, artWidth: Dp): Dp = artTop(topInset) + artWidth / CARD_ASPECT + BelowArt

/**
 * The stage. [onPrevious]/[onNext] null hides the turns and disables the swipe (no browse order). The art opens the
 * viewer through [onView] when [heroDescription] is set, as does the separate enlarge button.
 */
@Composable
internal fun CardStage(
    detail: CardDetail,
    photos: OwnPhotos,
    topInset: Dp,
    viewport: Dp,
    heroDescription: String?,
    openLabel: String,
    onView: () -> Unit,
    onPrevious: (() -> Unit)?,
    onNext: (() -> Unit)?,
) {
    val card = detail.card
    val own = photos.firstOf(detail.copies.filter { it.card.language == card.language }.map { it.copy.uuid })
    var art by remember(card.id, card.language, own) { mutableStateOf<Painter?>(null) }
    var drag by remember { mutableFloatStateOf(0f) }
    // The gesture keeps running across recompositions; it calls whatever the latest turns are.
    val previous by rememberUpdatedState(onPrevious)
    val next by rememberUpdatedState(onNext)
    val canTurn = onPrevious != null && onNext != null
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val fontScale = LocalDensity.current.fontScale
    val shape = RoundedCornerShape(percent = 5)
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val artWidth = stageArtWidth(maxWidth, viewport, fontScale)
        val height = stageHeight(topInset, artWidth)
        val stageWidth = maxWidth
        Box(
            Modifier
                .fillMaxWidth()
                .height(height)
                .clipToBounds()
                .background(stageSky(card.energyType))
                .then(
                    if (canTurn) {
                        Modifier.pointerInput(rtl) {
                            val threshold = 50.dp.toPx()
                            detectHorizontalDragGestures(
                                onDragStart = { drag = 0f },
                                onDragCancel = { drag = 0f },
                                onDragEnd = {
                                    // Dragged towards the start: the next card comes in from the end side, as in the study.
                                    if (abs(drag) > threshold) (if ((drag < 0) != rtl) next else previous)?.invoke()
                                    drag = 0f
                                },
                            ) { change, amount ->
                                change.consume()
                                drag += amount
                            }
                        }
                    } else {
                        Modifier
                    },
                ),
        ) {
            Scenery(art, stageWidth)
            Box(
                Modifier
                    .matchParentSize()
                    .background(Brush.verticalGradient(0f to WashTop, 0.58f to Color.Transparent, 1f to WashBottom)),
            )
            // Focus and TalkBack order: previous, art, next, enlarge (the floating back and heart come before the
            // stage, from the screen).
            val turnTop = artTop(topInset) + artWidth / CARD_ASPECT / 2 - TurnHeight / 2
            if (onPrevious != null) {
                Turn(
                    icon = R.drawable.ic_chevron_right,
                    label = stringResource(R.string.library_previous),
                    onClick = onPrevious,
                    mirrored = true,
                    modifier = Modifier.align(Alignment.TopStart).padding(start = 3.dp, top = turnTop),
                )
            }
            Box(
                Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = artTop(topInset))
                    .graphicsLayer { translationX = drag * 0.4f },
            ) {
                CardImage(
                    card = card,
                    localId = card.localId,
                    printedTotal = detail.set?.printedTotal,
                    modifier = Modifier
                        .width(artWidth)
                        // The study's two-part shadow: a long soft one and a short dark one.
                        .shadow(16.dp, shape, ambientColor = ShadowTint, spotColor = ShadowTint)
                        .then(
                            if (heroDescription != null) {
                                Modifier
                                    .focusRing(shape)
                                    .clip(shape)
                                    .clickable(onClickLabel = openLabel, role = Role.Button, onClick = onView)
                                    .clearAndSetSemantics { contentDescription = heroDescription }
                            } else {
                                Modifier
                            },
                        ),
                    ownPhoto = own,
                    onImageLoaded = { art = it },
                    preferOwnPhoto = photos.preferOwn,
                    quality = ImageQuality.HIGH,
                )
            }
            if (onNext != null) {
                Turn(
                    icon = R.drawable.ic_chevron_right,
                    label = stringResource(R.string.library_next),
                    onClick = onNext,
                    mirrored = false,
                    modifier = Modifier.align(Alignment.TopEnd).padding(end = 3.dp, top = turnTop),
                )
            }
            if (heroDescription != null) {
                FloatingTool(
                    icon = R.drawable.ic_expand_view,
                    label = stringResource(R.string.library_enlarge),
                    onClick = onView,
                    iconSize = 18.dp,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(end = Spacing.lg, bottom = FaceOverlap + Spacing.lg),
                )
            }
            // The face's rounded top edge, over the stage.
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .height(FaceOverlap)
                    .background(
                        MaterialTheme.colorScheme.background,
                        RoundedCornerShape(topStart = FaceOverlap, topEnd = FaceOverlap),
                    ),
            )
        }
    }
}

private val TurnHeight = 75.dp
private val ShadowTint = Color(0xFF2B1025)

/** The study's `.turn`: a white chevron with a drop shadow, 46 × 75, at the art's middle. */
@Composable
private fun Turn(@DrawableRes icon: Int, label: String, onClick: () -> Unit, mirrored: Boolean, modifier: Modifier) {
    Box(
        modifier
            .size(48.dp, TurnHeight)
            .focusRing(RoundedCornerShape(12.dp))
            .clip(RoundedCornerShape(12.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        // A soft dark copy under the white chevron stands in for CSS drop-shadow.
        Icon(
            painterResource(icon),
            contentDescription = null,
            tint = ShadowTint.copy(alpha = 0.45f),
            modifier = Modifier.size(34.dp).offset(y = 1.dp).graphicsLayer { if (mirrored) scaleX = -1f }
                .then(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Modifier.blur(2.dp) else Modifier),
        )
        Icon(
            painterResource(icon),
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier.size(34.dp).graphicsLayer { if (mirrored) scaleX = -1f },
        )
    }
}

/**
 * The study's `.scenery`: the art again, mirrored, 136 % of the stage wide and shifted up, blurred 3 px and a little
 * more saturated. Without RenderEffect blur (before Android 12) only the sky shows: never a second sharp print.
 */
@Composable
private fun Scenery(art: Painter?, stageWidth: Dp) {
    if (art == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
    val width = stageWidth * 1.36f
    Image(
        painter = art,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        colorFilter = Saturate,
        modifier = Modifier
            .wrapContentSize(Alignment.TopCenter, unbounded = true)
            .offset(y = -(width / CARD_ASPECT) * 0.14f)
            .requiredSize(width, width / CARD_ASPECT)
            .graphicsLayer { scaleX = -1f }
            .blur(3.dp),
    )
}

/** Behind the scenery while it loads (the study's per-card `--sky`): the card's energy colour, much lightened. */
@Composable
private fun stageSky(type: de.fabianduerkop.cardindex.model.EnergyType?): Color {
    val paper = SunprintLight.Paper
    return if (type == null) MaterialTheme.colorScheme.surfaceContainer else lerp(paper, EnergyColors.fill(type), 0.42f)
}

/** A round floating tool on the stage (`.tools .round`, `.zoom`): paper fill, ink icon in both themes. */
@Composable
internal fun FloatingTool(
    @DrawableRes icon: Int,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    size: Dp = 48.dp,
    iconSize: Dp = 22.dp,
    tint: Color = ToolInk,
    state: String? = null,
) {
    Box(
        modifier
            .size(size)
            .shadow(3.dp, CircleShape, ambientColor = ShadowTint, spotColor = ShadowTint)
            .focusRing(CircleShape)
            .clip(CircleShape)
            .background(ToolFill)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics {
                contentDescription = label
                if (state != null) stateDescription = state
            },
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = tint, modifier = Modifier.size(iconSize))
    }
}

/** The study's pressed heart (`#ce3b36`), the theme's coral accent. */
internal val SavedHeart = SunprintLight.Accent

/**
 * The fixed foot (`.foot`): "Add to collection" / "Add another copy" as the one solid button and the price-alert
 * bell. [alertsActive] tints the bell as in the study when this card has alerts.
 */
@Composable
internal fun StageActionBar(
    owned: Boolean,
    alertsActive: Boolean,
    onAdd: () -> Unit,
    onAlerts: () -> Unit,
) {
    Surface(color = MaterialTheme.colorScheme.background) {
        Column(Modifier.navigationBarsPadding()) {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(
                Modifier.fillMaxWidth().padding(horizontal = ScreenPadding).padding(top = 12.dp, bottom = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val shape = MaterialTheme.shapes.medium
                val colors = MaterialTheme.colorScheme
                Row(
                    Modifier
                        .weight(1f)
                        .heightIn(min = 50.dp)
                        .focusRing(shape)
                        .clip(shape)
                        .background(colors.primary)
                        .clickable(role = Role.Button, onClick = onAdd)
                        .padding(horizontal = 13.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(painterResource(R.drawable.ic_add), null, tint = colors.onPrimary, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(7.dp))
                    Text(
                        stringResource(if (owned) R.string.library_another else R.string.library_add),
                        color = colors.onPrimary,
                        fontSize = 15.sp,
                        fontWeight = FontWeight(690),
                        style = MaterialTheme.typography.labelLarge,
                        modifier = Modifier.padding(vertical = Spacing.sm),
                    )
                }
                val rise = LumifoilTheme.colors.positive
                val alertsLabel = stringResource(R.string.alerts_title)
                Box(
                    Modifier
                        .size(50.dp)
                        .focusRing(shape)
                        .clip(shape)
                        .background(if (alertsActive) rise.copy(alpha = 0.16f).compositeOver(colors.background) else colors.surfaceContainer)
                        .clickable(role = Role.Button, onClick = onAlerts)
                        .semantics { contentDescription = alertsLabel },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painterResource(R.drawable.ic_price_bell),
                        contentDescription = null,
                        tint = if (alertsActive) rise else colors.onSurface,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
        }
    }
}

/**
 * Gold stars as printed on the card, only for the rarities whose mark is unambiguous (the study shows them for
 * illustration rares): 1 illustration rare, 2 special illustration rare, 3 hyper rare. Other rarities get none.
 */
internal fun rarityStars(rarity: String?): Int = when (rarity?.trim()?.lowercase()) {
    "illustration rare" -> 1
    "special illustration rare" -> 2
    "hyper rare" -> 3
    else -> 0
}

/** The study's filled star (`icons.star`), drawn from its path: there is no star drawable. */
private val StarPath by lazy {
    PathParser().parsePathString("M12 1 15.3 8 23 9 17.5 14.4 18.8 22 12 18.4 5.2 22 6.5 14.4 1 9 8.7 8Z").toPath()
}

/** One gold rarity star, decorative. */
@Composable
internal fun RarityStar(color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        scale(size.minDimension / 24f, pivot = Offset.Zero) { drawPath(StarPath, color) }
    }
}

/** Only a resumed destination can override the app theme. Outgoing cards may still be composed during navigation. */
@Composable
internal fun StatusBarIcons(darkIcons: Boolean, restore: Boolean? = null) {
    val view = LocalView.current
    if (view.isInEditMode) return
    val window = view.context.findActivity()?.window ?: return
    if (restore == null) {
        DisposableEffect(view, darkIcons) {
            WindowCompat.getInsetsController(window, view).isAppearanceLightStatusBars = darkIcons
            onDispose {}
        }
    } else {
        LifecycleResumeEffect(view, darkIcons, restore) {
            val controller = WindowCompat.getInsetsController(window, view)
            controller.isAppearanceLightStatusBars = darkIcons
            onPauseOrDispose { controller.isAppearanceLightStatusBars = restore }
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
