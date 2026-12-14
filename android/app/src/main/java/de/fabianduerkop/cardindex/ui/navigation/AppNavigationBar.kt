// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.navigation

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.Spacing

/** Settings lives in the two library headers. Only the three frequent destinations take thumb space. */
@Composable
fun AppNavigationBar(
    isSelected: (TopLevelDestination) -> Boolean,
    onSelect: (TopLevelDestination) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.background(colors.background).navigationBarsPadding()) {
        HorizontalDivider(color = colors.outlineVariant)
        Row(
            Modifier.fillMaxWidth().selectableGroup().padding(horizontal = Spacing.gutter, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            @Composable
            fun Destination(target: TopLevelDestination) {
                val selected = isSelected(target)
                val scan = target == TopLevelDestination.SCAN
                val color = when {
                    scan -> colors.onPrimary
                    selected -> colors.onSurface
                    else -> colors.onSurfaceVariant
                }
                val icon: @Composable () -> Unit = {
                    Icon(painterResource(target.icon), null, Modifier.size(22.dp), tint = color)
                }
                val label: @Composable () -> Unit = {
                    val style = if (scan) MaterialTheme.typography.labelLarge else MaterialTheme.typography.labelMedium
                    Text(
                        stringResource(if (target == TopLevelDestination.COLLECTIONS) R.string.library_title else target.label),
                        style = style,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        autoSize = TextAutoSize.StepBased(
                            minFontSize = minOf(with(LocalDensity.current) { 12.dp.toSp() }.value, style.fontSize.value).sp,
                            maxFontSize = style.fontSize,
                        ),
                        fontWeight = if (selected || scan) FontWeight.Bold else FontWeight.Medium,
                        color = color,
                    )
                }
                val shape = if (scan) CircleShape else MaterialTheme.shapes.medium
                val button = Modifier.focusRing(shape).clip(shape)
                    .selectable(selected, role = Role.Tab, onClick = { onSelect(target) })
                    .heightIn(min = 48.dp)
                if (scan) {
                    Row(
                        button.fillMaxWidth().background(colors.primary).padding(horizontal = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally),
                        verticalAlignment = Alignment.CenterVertically,
                    ) { icon(); label() }
                } else {
                    Column(button.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically)) { icon(); label() }
                }
            }
            Box(Modifier.weight(1f)) { Destination(TopLevelDestination.COLLECTIONS) }
            Box(Modifier.weight(1.43f), contentAlignment = Alignment.Center) {
                Box(Modifier.widthIn(max = 125.dp).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Destination(TopLevelDestination.SCAN)
                }
            }
            Box(Modifier.weight(1f)) { Destination(TopLevelDestination.SEARCH) }
        }
    }
}
