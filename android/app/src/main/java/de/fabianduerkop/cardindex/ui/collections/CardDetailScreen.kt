// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.layout.displayCutout
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import coil3.compose.AsyncImage
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.alerts.AlertDirection
import de.fabianduerkop.cardindex.data.alerts.PriceAlert
import de.fabianduerkop.cardindex.data.collections.CardDetail
import de.fabianduerkop.cardindex.data.db.CopyWithCard
import de.fabianduerkop.cardindex.data.db.OwnedCopyEntity
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.data.prices.PriceQuote
import de.fabianduerkop.cardindex.data.prices.PriceSelection
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.UiLocale
import de.fabianduerkop.cardindex.ui.components.CARD_ASPECT
import de.fabianduerkop.cardindex.ui.components.CardImage
import de.fabianduerkop.cardindex.ui.components.CardViewer
import de.fabianduerkop.cardindex.ui.components.CardViewerImage
import de.fabianduerkop.cardindex.ui.components.CollectorNumber
import de.fabianduerkop.cardindex.ui.components.DemoHeaderHeight
import de.fabianduerkop.cardindex.ui.components.FooterFade
import de.fabianduerkop.cardindex.ui.components.FooterFadeHeight
import de.fabianduerkop.cardindex.ui.components.JoinedText
import de.fabianduerkop.cardindex.ui.components.LocalVideoDemo
import de.fabianduerkop.cardindex.ui.components.PlaceholderText
import de.fabianduerkop.cardindex.ui.components.SecondaryButton
import de.fabianduerkop.cardindex.ui.components.SectionHeader
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.demoBrandTop
import de.fabianduerkop.cardindex.ui.components.demoModalModifier
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.components.numberWithTotal
import de.fabianduerkop.cardindex.ui.components.padCollectorNumber
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import de.fabianduerkop.cardindex.ui.theme.Spacing
import de.fabianduerkop.cardindex.ui.theme.SunprintLight
import java.io.File
import java.time.ZoneId

/**
 * Card detail in the Sunprint layout (design/mockups/sunprint): a full-bleed stage with the art on a blurred, mirrored
 * crop of itself behind the status bar, floating back and heart, previous/next turns and swipe through the list the
 * card was opened from ([LocalBrowseOrder]), and a separate enlarge button. The paper face overlaps the stage with a
 * rounded edge and carries the identity, the price with its Pro chart, the copies and the wishlist action. "Add to
 * collection" and the price-alert bell stay in a fixed foot. Tapping the art, the enlarge button or a copy's photo in
 * the copy sheet opens the full-screen [CardViewer]. Opened from Collections and from Search.
 */
@Composable
fun CardDetailScreen(
    onBack: () -> Unit,
    onBrowse: (String, String) -> Unit = { _, _ -> },
    viewModel: CardDetailViewModel = viewModel(
        factory = containerViewModelFactory { container, saved ->
            CardDetailViewModel(
                container.collections,
                container.ownPhotos,
                container.scans,
                container.prices,
                container.primaryPriceSource,
                container.priceHistory,
                container.entitlements.isPro,
                container.priceAlerts,
                saved,
            )
        },
    ),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val history by viewModel.history.collectAsStateWithLifecycle()
    val alerts by viewModel.alerts.collectAsStateWithLifecycle()
    val wanted by viewModel.wanted.collectAsStateWithLifecycle()
    val askNotifications = rememberNotificationPermissionRequest()
    val detail = state.detail
    var editing by remember { mutableStateOf<OwnedCopyEntity?>(null) }
    val context = LocalContext.current
    var pickingFor by rememberSaveable { mutableStateOf<String?>(null) }
    // The viewer's page while it is open (#166); kept across rotation.
    var viewing by rememberSaveable { mutableStateOf<Int?>(null) }
    // The alerts sheet (Pro) or the note that alerts come with Pro (free).
    var alertsOpen by rememberSaveable { mutableStateOf(false) }
    val images = remember(detail, state.photos) { detail?.let { detailImages(it, state.photos) } }
    val pages = if (detail != null && images != null) viewerImages(detail, images) else null
    val pickPhoto = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        val uuid = pickingFor
        if (uri != null && uuid != null) {
            viewModel.setPhoto(context.contentResolver, uri, uuid) {
                Toast.makeText(context, R.string.copy_photo_failed, Toast.LENGTH_LONG).show()
            }
        }
        pickingFor = null
    }

    val order = LocalBrowseOrder.current.cards
    val neighbours = detail?.let { browseNeighbours(order, it.card.key) }
    val showWishlist = detail != null && (wanted || detail.ownedHereAndElsewhere().first == 0)
    val listState = rememberLazyListState()
    val colors = MaterialTheme.colorScheme
    val dark = colors.background.luminance() < 0.5f
    val density = LocalDensity.current
    val topInset = if (LocalVideoDemo.current) {
        maxOf(DemoHeaderHeight + demoBrandTop(), WindowInsets.displayCutout.asPaddingValues().calculateTopPadding())
    } else WindowInsets.statusBars.asPaddingValues().calculateTopPadding()

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .background(colors.background)
            .semantics { paneTitle = detail?.card?.name.orEmpty() },
    ) {
        val viewport = maxHeight
        val stage = stageHeight(topInset, stageArtWidth(maxWidth, viewport, density.fontScale))
        // Once the stage has gone under the floating tools, they get a paper band, and the status icons follow the
        // page again instead of the stage's light wash.
        val bandHeight = topInset + ToolsHeight
        val scrolled by remember(stage, bandHeight) {
            derivedStateOf {
                listState.firstVisibleItemIndex > 0 ||
                    listState.firstVisibleItemScrollOffset > with(density) { (stage - bandHeight - FaceOverlap).toPx() }
            }
        }
        StatusBarIcons(darkIcons = !(scrolled && dark), restore = !dark)
        Column(Modifier.fillMaxSize()) {
            Box(Modifier.weight(1f).fillMaxWidth()) {
                // First in placement, so keyboard focus and TalkBack reach back and heart before the page; drawn on top.
                FloatingTools(
                    wanted = wanted,
                    showHeart = showWishlist,
                    onBack = onBack,
                    onHeart = { detail?.let { viewModel.setWanted(it.card, !wanted) } },
                    band = scrolled,
                    bandHeight = bandHeight,
                    modifier = Modifier.zIndex(1f),
                )
                when {
                    state.loading -> Unit
                    detail == null -> PlaceholderText(
                        stringResource(R.string.collections_card_unknown),
                        Modifier.padding(top = bandHeight).padding(ScreenPadding),
                    )
                    else -> DetailList(
                        listState = listState,
                        detail = detail,
                        state = state,
                        topInset = topInset,
                        viewport = viewport,
                        history = history,
                        wanted = wanted,
                        showWishlist = showWishlist,
                        pages = pages,
                        images = images,
                        onView = { viewing = it },
                        onPrevious = neighbours?.let { (previous, _) -> { onBrowse(previous.id, previous.language) } },
                        onNext = neighbours?.let { (_, next) -> { onBrowse(next.id, next.language) } },
                        onEdit = { editing = it },
                        viewModel = viewModel,
                    )
                }
                // As on Review: the list fades into the foot instead of a line being cut at it (#218).
                FooterFade(Modifier.align(Alignment.BottomCenter))
            }
            if (detail != null) {
                StageActionBar(
                    owned = detail.ownedHereAndElsewhere().first > 0,
                    alertsActive = alerts?.isNotEmpty() == true,
                    onAdd = { editing = newCopyOf(detail.card) },
                    onAlerts = { alertsOpen = true },
                )
            } else {
                Spacer(Modifier.navigationBarsPadding())
            }
        }
    }

    if (alertsOpen && detail != null) {
        AlertsSheet(
            detail = detail,
            state = state,
            alerts = alerts,
            onCreate = { quote, direction, threshold ->
                viewModel.createAlert(quote, direction, threshold, onFirst = askNotifications)
            },
            onDelete = viewModel::deleteAlert,
            onDismiss = { alertsOpen = false },
        )
    }

    val copy = editing
    if (copy != null && detail != null) {
        val initialCollections by viewModel.collectionIdsOf(copy.id).collectAsStateWithLifecycle(emptySet())
        CopySheet(
            title = cardTitle(detail),
            copy = copy,
            prints = detail.prints,
            collections = state.collections,
            initialCollections = initialCollections,
            onDismiss = { editing = null },
            onSave = { saved, collections ->
                viewModel.save(saved, collections)
                editing = null
            },
            onDelete = if (copy.id == 0L) null else {
                {
                    viewModel.delete(copy.id)
                    editing = null
                }
            },
            extraContent = { draft ->
                // Photos belong to saved copies only, so a cancelled new copy leaves no file behind.
                if (draft.id != 0L) {
                    OwnPhotoField(
                        photo = state.photos.of(draft.uuid),
                        onView = { images?.indexOfPhoto(draft.uuid)?.let { viewing = it } },
                        onPick = {
                            pickingFor = draft.uuid
                            pickPhoto.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                        },
                        onRemove = { viewModel.removePhoto(draft.uuid) },
                    )
                }
            },
        )
    }

    val page = viewing
    if (page != null && !pages.isNullOrEmpty()) {
        CardViewer(images = pages, initialPage = page.coerceIn(pages.indices), onDismiss = { viewing = null })
    }
}

/** The study's `.tools` row: 16 dp in from the edges below the status bar, 42 dp round buttons (48 for touch). */
private val ToolsHeight = 64.dp

/**
 * Back and the wishlist heart, floating over the stage and staying put while the page scrolls. With [band] a paper
 * band with a rule fills in behind them and the status bar, so text never scrolls under the status icons.
 */
@Composable
private fun FloatingTools(
    wanted: Boolean,
    showHeart: Boolean,
    onBack: () -> Unit,
    onHeart: () -> Unit,
    band: Boolean,
    bandHeight: Dp,
    modifier: Modifier = Modifier,
) {
    val alpha by animateFloatAsState(if (band) 1f else 0f, label = "band")
    Box(modifier.fillMaxWidth().semantics { isTraversalGroup = true; traversalIndex = -1f }) {
        Column(Modifier.fillMaxWidth().graphicsLayer { this.alpha = alpha }) {
            Box(Modifier.fillMaxWidth().height(bandHeight).background(MaterialTheme.colorScheme.background))
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
        Row(
            Modifier
                .fillMaxWidth()
                .then(if (LocalVideoDemo.current) Modifier.padding(top = bandHeight - ToolsHeight) else Modifier.statusBarsPadding())
                .padding(horizontal = Spacing.md, vertical = Spacing.sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            FloatingTool(R.drawable.ic_arrow_back, stringResource(R.string.action_back), onBack)
            Spacer(Modifier.weight(1f))
            // Same eligibility as the labelled action below. Never offer an already owned print as a new want.
            if (showHeart) {
                FloatingTool(
                    icon = if (wanted) R.drawable.ic_heart_filled else R.drawable.ic_heart,
                    label = stringResource(if (wanted) R.string.wishlist_remove else R.string.wishlist_add),
                    onClick = onHeart,
                    tint = if (wanted) SavedHeart else SunprintLight.Ink,
                )
            }
        }
    }
}

/** The scrolling page: stage, identity, price with chart, copies and the wishlist action. */
@Composable
private fun DetailList(
    listState: LazyListState,
    detail: CardDetail,
    state: CardDetailUiState,
    topInset: Dp,
    viewport: Dp,
    history: HistoryUiState?,
    wanted: Boolean,
    showWishlist: Boolean,
    pages: List<CardViewerImage>?,
    images: DetailImages?,
    onView: (Int) -> Unit,
    onPrevious: (() -> Unit)?,
    onNext: (() -> Unit)?,
    onEdit: (OwnedCopyEntity) -> Unit,
    viewModel: CardDetailViewModel,
) {
    LazyColumn(Modifier.fillMaxSize(), state = listState) {
        item(key = "stage") {
            CardStage(
                detail = detail,
                photos = state.photos,
                topInset = topInset,
                viewport = viewport,
                // Without art the placeholder stands in; other prints' photos open from it, named as such.
                heroDescription = when {
                    pages.isNullOrEmpty() -> null
                    images?.heroIndex == null -> stringResource(R.string.card_detail_placeholder_photos)
                    else -> pages.getOrNull(images.heroIndex)?.description
                },
                openLabel = stringResource(
                    if (images?.heroIndex == null) R.string.viewer_open_photos else R.string.viewer_open,
                ),
                onView = { onView(images?.heroIndex ?: 0) },
                onPrevious = onPrevious,
                onNext = onNext,
            )
        }
        item(key = "identity") { CardIdentity(detail) }
        item(key = "price") {
            // Price the printing the user owns in this language, or the print's default if they own none.
            val (finish, edition) = detail.pricedPrinting()
            PriceBox(
                prices = state.prices,
                primary = state.source,
                finish = finish,
                edition = edition,
                cardLanguage = detail.card.language,
                modifier = Modifier.padding(horizontal = ScreenPadding),
                load = state.priceLoad,
                onRetry = viewModel::retryPrices,
                onMarket = viewModel::showMarket,
                history = history,
                onRange = viewModel::setHistoryRange,
            )
        }
        item(key = "copies") {
            val (here, elsewhere) = detail.ownedHereAndElsewhere()
            SectionHeader(
                stringResource(
                    if (elsewhere > 0) R.string.collections_your_copies_all_languages else R.string.collections_your_copies,
                    here + elsewhere,
                ),
                Modifier.padding(horizontal = ScreenPadding),
            )
            if (detail.copies.isNotEmpty()) {
                HorizontalDivider(Modifier.padding(horizontal = ScreenPadding), color = MaterialTheme.colorScheme.outlineVariant)
            }
        }
        // Rows that would read the same (same printing, condition, binders, language and day) get a number.
        val ordinals = copyOrdinals(detail.copies, state.memberships)
        items(detail.copies, key = { it.copy.id }) { item ->
            CopyRow(
                ordinal = ordinals[item.copy.id],
                shownLanguage = detail.card.language,
                item = item,
                memberships = state.memberships[item.copy.id].orEmpty(),
                showCard = false,
                photos = state.photos,
                onClick = { onEdit(item.copy) },
            )
        }
        // An owned card is rarely wished for: a quiet action after its copies (#250). Not offered for a print the
        // user owns in this language, where a want would read "You own it now" at once; one already on the wishlist
        // can still be taken off.
        if (showWishlist) {
            item(key = "wishlist") {
                WishlistToggle(
                    wanted,
                    owned = detail.copies.isNotEmpty(),
                    onChange = { viewModel.setWanted(detail.card, it) },
                    modifier = Modifier.padding(horizontal = ScreenPadding).padding(top = Spacing.sm),
                )
            }
        }
        // At least the fade's height, so the last row rests clear of it.
        item { Spacer(Modifier.height(FooterFadeHeight + Spacing.md)) }
    }
}

/**
 * Pro: the existing alerts block for this card in a sheet. Free: what the bell would do, with Foilark Pro.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AlertsSheet(
    detail: CardDetail,
    state: CardDetailUiState,
    alerts: List<PriceAlert>?,
    onCreate: (PriceQuote, AlertDirection, Long) -> Unit,
    onDelete: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        modifier = demoModalModifier(),
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = MaterialTheme.shapes.extraLarge.copy(bottomStart = CornerSize(0.dp), bottomEnd = CornerSize(0.dp)),
        containerColor = MaterialTheme.colorScheme.background,
    ) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ScreenPadding)
                .padding(bottom = Spacing.xl)
                .navigationBarsPadding(),
        ) {
            Text(
                stringResource(R.string.alerts_title),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.semantics { heading() },
            )
            Text(
                cardTitle(detail),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = Spacing.xs, bottom = Spacing.md),
            )
            if (alerts == null) {
                Text(stringResource(R.string.library_pro_alert), style = MaterialTheme.typography.bodyLarge)
            } else {
                val (finish, edition) = detail.pricedPrinting()
                val (main, secondary) = PriceSelection.pair(state.prices, state.source, finish, edition, detail.card.language)
                PriceAlertsBlock(
                    alerts = alerts,
                    quotes = listOfNotNull(main, secondary),
                    onCreate = onCreate,
                    onDelete = onDelete,
                )
            }
        }
    }
}

/** The viewer's pages with their names and what TalkBack says for each (#166). */
@Composable
private fun viewerImages(detail: CardDetail, images: DetailImages): List<CardViewerImage> {
    val title = cardTitle(detail)
    return images.images.map { image ->
        when (image) {
            is DetailImage.Official -> CardViewerImage(
                model = image.model,
                label = viewerTitle(detail),
                description = stringResource(R.string.viewer_official_description, title),
                foil = image.foil,
            )
            is DetailImage.OwnPhoto -> {
                val copy = listOf(
                    stringResource(R.string.collections_copy_line, image.copy.copy.quantity, copyDescription(image.copy.copy)),
                    languageName(image.copy.card.language),
                ).joinToString(", ")
                CardViewerImage(
                    model = image.model,
                    label = stringResource(R.string.viewer_own_photo, copy),
                    description = stringResource(R.string.viewer_own_photo_description, title, copy),
                    key = "photo:" + image.copy.copy.uuid,
                    ownPhoto = true,
                )
            }
        }
    }
}

/** The labelled alternative to the header heart sits below the copies, leaving room for the market price. */
@Composable
private fun WishlistToggle(wanted: Boolean, owned: Boolean, onChange: (Boolean) -> Unit, modifier: Modifier = Modifier) {
    Column(modifier) {
        if (wanted) {
            Text(
                stringResource(R.string.wishlist_on),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(bottom = Spacing.xs),
            )
        }
        val label = stringResource(if (wanted) R.string.wishlist_remove else R.string.wishlist_add)
        if (owned) {
            TextAction(label, onClick = { onChange(!wanted) }, alignToText = true)
        } else {
            SecondaryButton(
                label,
                onClick = { onChange(!wanted) },
                icon = if (wanted) R.drawable.ic_remove else R.drawable.ic_add,
            )
        }
    }
}

/** "003/165 Venusaur ex, 151": the number as everywhere else on screen, for the viewer's header. */
@Composable
private fun viewerTitle(detail: CardDetail): String {
    val set = detail.set
    val number = numberWithTotal(detail.card.localId, set?.printedTotal)
    return listOfNotNull("$number ${detail.card.name}", set?.name).joinToString(", ")
}

@Composable
private fun cardTitle(detail: CardDetail): String {
    val set = detail.set
    val number = padCollectorNumber(detail.card.localId, set?.printedTotal)
    return listOfNotNull("$number ${detail.card.name}", set?.name).joinToString(", ")
}

/**
 * The face's identity block (`.identity`): name and collector number, then set, set code, language and rarity with
 * its printed stars, and what the user owns. Long names and large type stack the number under the name.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun CardIdentity(detail: CardDetail) {
    val card = detail.card
    val set = detail.set
    val fontScale = LocalDensity.current.fontScale
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.padding(horizontal = ScreenPadding).padding(top = Spacing.xxs)) {
        val name: @Composable (Modifier) -> Unit = { modifier ->
            Text(card.name, style = MaterialTheme.typography.headlineMedium, modifier = modifier.semantics { heading() })
        }
        val number: @Composable () -> Unit = {
            CollectorNumber(card.localId, set?.printedTotal, style = MaterialTheme.typography.titleLarge)
        }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            if (isNarrowRow(maxWidth, fontScale) || numberWithTotal(card.localId, set?.printedTotal).length > 9) {
                Column {
                    name(Modifier)
                    number()
                }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.sm)) {
                    name(Modifier.weight(1f))
                    number()
                }
            }
        }
        // "151 · MEW · EN · ★★ Special illustration rare": short on screen, spoken in full.
        val language = languageName(card.language)
        val code = set?.code?.takeIf { it.isNotBlank() && !it.equals(set.name, ignoreCase = true) }
        val rarity = card.rarity?.takeIf { it.isNotBlank() }
        val stars = rarityStars(rarity)
        val (here, elsewhere) = detail.ownedHereAndElsewhere()
        val owned = if (here > 0 && elsewhere == 0) pluralStringResource(R.plurals.card_owned_copies, here, here) else null
        val spoken = listOfNotNull(set?.name, code, language, rarity, owned).joinToString(", ")
        FlowRow(
            Modifier.padding(top = 5.dp).clearAndSetSemantics { contentDescription = spoken },
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.Center,
        ) {
            val style = MaterialTheme.typography.bodySmall
            val parts = listOfNotNull(set?.name, code, card.language.uppercase(UiLocale.current))
            parts.forEachIndexed { index, part ->
                if (index > 0) Text("·", style = style, color = muted)
                Text(part, style = style, color = muted)
            }
            if (rarity != null) {
                if (parts.isNotEmpty()) Text("·", style = style, color = muted)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    repeat(stars) { RarityStar(MaterialTheme.colorScheme.tertiary, Modifier.size(13.dp)) }
                    if (stars > 0) Spacer(Modifier.width(Spacing.xs))
                    Text(rarity, style = style, color = muted)
                }
            }
            if (owned != null) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(painterResource(R.drawable.ic_check), null, tint = muted, modifier = Modifier.size(15.dp))
                    Text(" ×$here", style = style, color = muted)
                }
            }
        }
        // Keep the full explanation when the user has copies in other languages (#250).
        if (elsewhere > 0) {
            Row(Modifier.padding(top = Spacing.xs), verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_check), contentDescription = null, tint = muted, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(Spacing.xs))
                JoinedText(
                    listOfNotNull(
                        if (here > 0) pluralStringResource(R.plurals.card_owned_copies, here, here) else null,
                        when {
                            here > 0 -> pluralStringResource(R.plurals.card_owned_more_languages, elsewhere, elsewhere)
                            else -> pluralStringResource(R.plurals.card_owned_other_languages, elsewhere, elsewhere)
                        },
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        }
        HorizontalDivider(Modifier.padding(top = 13.dp, bottom = Spacing.xxs), color = MaterialTheme.colorScheme.outlineVariant)
    }
}

/** Copies of the shown print in its language, and of the same card in the user's other languages. */
internal fun CardDetail.ownedHereAndElsewhere(): Pair<Int, Int> {
    val (here, elsewhere) = copies.partition { it.card.language == card.language }
    return here.sumOf { it.copy.quantity } to elsewhere.sumOf { it.copy.quantity }
}

/** The own-photo row of the copy sheet: thumbnail (tap to view it full screen, #166), pick or replace, remove. */
@Composable
private fun OwnPhotoField(photo: File?, onView: () -> Unit, onPick: () -> Unit, onRemove: () -> Unit) {
    Text(stringResource(R.string.copy_photo), style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = Spacing.sm))
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        if (photo != null) {
            AsyncImage(
                model = photo,
                contentDescription = stringResource(R.string.copy_photo),
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .width(56.dp)
                    .aspectRatio(CARD_ASPECT)
                    .focusRing(MaterialTheme.shapes.small)
                    .clip(MaterialTheme.shapes.small)
                    .clickable(onClickLabel = stringResource(R.string.viewer_open), role = Role.Button, onClick = onView),
            )
        }
        TextAction(stringResource(if (photo == null) R.string.copy_photo_add else R.string.copy_photo_replace), onClick = onPick)
        if (photo != null) {
            var removing by remember(photo) { mutableStateOf(false) }
            TextAction(stringResource(R.string.copy_photo_remove), onClick = { removing = true })
            if (removing) ConfirmDeleteDialog(
                title = stringResource(R.string.copy_photo_remove),
                text = stringResource(R.string.dev_photo_remove),
                confirm = stringResource(R.string.copy_photo_remove),
                onConfirm = { removing = false; onRemove() },
                onDismiss = { removing = false },
            )
        }
    }
    Text(
        stringResource(R.string.copy_photo_hint),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/**
 * One copy in a list: "2× Holo, LP" with its collections and purchase date, and the purchase price on the right.
 * With [showCard] the row leads with the collector number and card name, for lists that mix cards. [trailing] replaces
 * the purchase price; it is told whether the row is stacked, so it can align to the start.
 *
 * On a narrow row ([isNarrowRow], e.g. 2x font size, #121) the number, the details and the price go under each other
 * at full width instead of side by side, where the details column shrank to one or two words per line.
 */
@Composable
internal fun CopyRow(
    item: CopyWithCard,
    memberships: List<String>,
    showCard: Boolean,
    photos: OwnPhotos,
    onClick: () -> Unit,
    trailing: @Composable ((stacked: Boolean) -> Unit)? = null,
    /** "Copy 2" when this row would otherwise read exactly like another one in the list (#221). */
    ordinal: Int? = null,
    /** The language the screen already names (card detail's print): said again only for a copy in another one. */
    shownLanguage: String? = null,
) {
    val copy = item.copy
    val fontScale = LocalDensity.current.fontScale
    BoxWithConstraints(
        Modifier
            .fillMaxWidth()
            .focusRing(MaterialTheme.shapes.small, gap = (-2).dp)
            .clickable(role = Role.Button, onClick = onClick),
    ) {
        val stacked = isNarrowRow(maxWidth, fontScale)
        Column(Modifier.fillMaxWidth().padding(horizontal = ScreenPadding)) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(vertical = Spacing.md),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (showCard && !stacked) {
                    CardImage(
                        card = item.card,
                        localId = item.card.localId,
                        printedTotal = item.set.printedTotal,
                        modifier = Modifier.padding(end = Spacing.md).width(44.dp),
                        ownPhoto = photos.of(copy.uuid),
                        preferOwnPhoto = photos.preferOwn,
                    )
                }
                Column(Modifier.weight(1f)) {
                    if (showCard) {
                        CollectorNumber(
                            localId = item.card.localId,
                            printedTotal = item.set.printedTotal,
                            style = MaterialTheme.typography.titleMedium,
                        )
                    }
                    Text(
                        text = if (showCard) item.card.name else stringResource(R.string.collections_copy_line, copy.quantity, copyDescription(copy)),
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    // Where the copy is, then where it came from: when they do not fit one line, each group gets
                    // its own, so "added Nov 18, 2026 · copy 1" stays together and no "·" ends a line (#250).
                    val where = buildList {
                        if (showCard) {
                            add(item.set.name)
                            add(stringResource(R.string.collections_copy_line, copy.quantity, copyDescription(copy)))
                        } else {
                            add(memberships.joinToString(", ").ifEmpty { stringResource(R.string.collections_in_no_binder) })
                        }
                        if (item.card.language != shownLanguage) add(languageName(item.card.language))
                    }
                    val provenance = buildList {
                        // Bought on, else added on: two otherwise equal copies are then told apart (#221). Dates
                        // never split across lines.
                        val bought = copy.purchaseDate
                        if (bought != null) {
                            add(stringResource(R.string.collections_bought_on, formatDate(bought).replace(' ', '\u00A0')))
                        } else if (!showCard) {
                            val added = formatDate(copy.createdAt.atZone(ZoneId.systemDefault()).toLocalDate())
                            add(stringResource(R.string.collections_added_on, added.replace(' ', '\u00A0')))
                        }
                        ordinal?.let { add(stringResource(R.string.collections_copy_ordinal, it)) }
                    }
                    // No line limit: at 1.3x font size two lines cut off the purchase date (#101).
                    JoinedText(
                        // " · " between facts, as in every other list's meta line (#221).
                        listOf(where, provenance),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    if (stacked) {
                        Box(Modifier.padding(top = Spacing.xs)) { CopyRowPrice(copy, trailing, stacked = true) }
                    }
                }
                if (!stacked) CopyRowPrice(copy, trailing, stacked = false)
                // The row opens the copy sheet; the chevron says so, as on the other list rows.
                Icon(
                    painterResource(R.drawable.ic_chevron_right),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(start = Spacing.xs).size(20.dp),
                )
            }
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

/**
 * "Copy 1", "Copy 2" for copies whose rows would otherwise be identical: same printing and condition, binders,
 * language and day bought or added. Copies that differ get none.
 */
internal fun copyOrdinals(copies: List<CopyWithCard>, memberships: Map<Long, List<String>>): Map<Long, Int> {
    val zone = ZoneId.systemDefault()
    return copies
        .groupBy { item ->
            val copy = item.copy
            listOf(
                copy.quantity, copy.finish, copy.edition, copy.condition, copy.grader, copy.grade, item.card.language,
                memberships[copy.id].orEmpty(), copy.purchaseDate ?: copy.createdAt.atZone(zone).toLocalDate(),
            )
        }
        .values
        .filter { it.size > 1 }
        .flatMap { group -> group.mapIndexed { index, item -> item.copy.id to index + 1 } }
        .toMap()
}

/** The trailing price of a [CopyRow]: the caller's [trailing], else what the copy was bought for. */
@Composable
private fun CopyRowPrice(copy: OwnedCopyEntity, trailing: @Composable ((stacked: Boolean) -> Unit)?, stacked: Boolean) {
    if (trailing != null) {
        trailing(stacked)
        return
    }
    val paid = copy.purchasePriceCents ?: return
    val currency = copy.purchaseCurrency ?: return
    if (stacked) {
        Text(
            stringResource(R.string.collections_paid_each_inline, Money.format(paid, currency)),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    } else {
        Column(horizontalAlignment = Alignment.End, modifier = Modifier.padding(start = Spacing.sm)) {
            Text(Money.format(paid, currency), style = MaterialTheme.typography.titleSmall)
            Text(
                stringResource(R.string.collections_paid_each),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.End,
            )
        }
    }
}

/**
 * Whether a list row is too narrow for a side column: its width at 1x font size ([width] / [fontScale]) is under
 * 300 dp. 411 dp at 1.3x (316) keeps the side column; 360 dp at 1.3x and anything at 2x stack.
 */
internal fun isNarrowRow(width: Dp, fontScale: Float): Boolean = width / fontScale < 300.dp
