// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.analytics.UsageStatsConsent
import de.fabianduerkop.cardindex.data.appContainer
import de.fabianduerkop.cardindex.ui.components.DetailScaffold
import de.fabianduerkop.cardindex.ui.components.PrimaryButton
import de.fabianduerkop.cardindex.ui.components.SecondaryButton
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.Spacing

/**
 * Consent for the opt-in usage statistics (#263, ADR 0017), built like the contribution consent: what is sent and
 * what is not, the 16+ confirmation (Art. 8 GDPR), and only "I agree" turns statistics on. Back and "Not now" leave
 * them off, and nothing is set up on the phone before the agreement.
 */
@Composable
fun UsageStatsConsentScreen(onBack: () -> Unit) {
    val container = LocalContext.current.appContainer
    DetailScaffold(title = stringResource(R.string.stats_consent_title), onBack = onBack) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .consumeWindowInsets(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = Spacing.gutter, vertical = Spacing.sm),
            verticalArrangement = Arrangement.spacedBy(Spacing.md),
        ) {
            Text(stringResource(R.string.stats_consent_body), style = MaterialTheme.typography.bodyLarge)
            SettingsHint(stringResource(R.string.stats_consent_version, UsageStatsConsent.VERSION))
            PrivacyPolicyLink()
            var ageConfirmed by rememberSaveable { mutableStateOf(false) }
            Row(
                Modifier
                    .fillMaxWidth()
                    .focusRing(MaterialTheme.shapes.small)
                    .toggleable(value = ageConfirmed, role = Role.Checkbox, onValueChange = { ageConfirmed = it })
                    .heightIn(min = Spacing.touchTarget)
                    .padding(vertical = Spacing.xxs),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Checkbox(checked = ageConfirmed, onCheckedChange = null, modifier = Modifier.padding(end = Spacing.md))
                Text(stringResource(R.string.contribute_age_confirm), style = MaterialTheme.typography.bodyLarge)
            }
            PrimaryButton(
                stringResource(R.string.stats_agree),
                onClick = {
                    container.settings.acceptUsageStatsConsent(UsageStatsConsent.VERSION)
                    container.usageStats.startIfEnabled()
                    onBack()
                },
                enabled = ageConfirmed,
                modifier = Modifier.fillMaxWidth(),
            )
            SecondaryButton(stringResource(R.string.contribute_decline), onClick = onBack, modifier = Modifier.fillMaxWidth())
        }
    }
}
