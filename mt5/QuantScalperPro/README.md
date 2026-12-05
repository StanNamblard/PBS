# QuantScalperPro (EA MT5)

EA de scalping forex : **retour à la moyenne en M1 dans le sens de la tendance M15**, avec des filtres de volatilité, de spread, de coûts, de sessions et de news, et un risque fixe en % du capital.

> ⚠️ Aucune performance future n'est garantie. Le scalping est très sensible aux coûts réels (spread, commission, slippage). Validez d'abord en backtest, puis en démo, avant le réel.

## Installation
1. Copiez `QuantScalperPro.mq5` dans `MQL5/Experts/` (dans MT5 : *Fichier → Ouvrir le dossier des données*).
2. Ouvrez-le dans MetaEditor et compilez-le (F7).
3. Attachez-le à un graphique EURUSD, GBPUSD ou USDJPY. Le timeframe du graphique n'a pas d'importance, l'EA utilise ses propres timeframes M1/M15.
4. Activez le *Trading algorithmique*.
5. Pour le filtre news en réel : *Outils → Options → Expert Advisors* (le calendrier MQL5 est intégré, aucune URL à autoriser).

## Logique
| Étape | Règle |
|---|---|
| Tendance (M15) | EMA50 > EMA200 et pente EMA50 sur 5 barres ≥ 0.5 pip → achats seulement (inverse pour les ventes) |
| Volatilité (M1) | ATR14 entre 0.8 et 6 pips ; ATR14/ATR100 entre 0.8 et 2.0 |
| Setup achat | La barre n-2 touche la bande basse de Bollinger(20, 2) avec RSI(7) < 25 |
| Confirmation | La barre n-1 clôture haussière. L'entrée se fait à l'ouverture de la barre suivante (pas de repaint) |
| Coûts | Spread ≤ 1.2 pip et (spread + commission) ≤ 25 % du TP |
| Sorties | SL = 1.5×ATR, TP = 1.2×ATR, break-even à +0.6×ATR, sortie temporelle après 20 barres |

## Paramètres et plages d'optimisation conseillées
| Paramètre | Défaut | Plage conseillée |
|---|---|---|
| InpEmaFast / InpEmaSlow | 50 / 200 | 30–80 / 150–250 |
| InpMinSlopePips | 0.5 | 0.2–1.5 |
| InpBBPeriod / InpBBDeviation | 20 / 2.0 | 15–30 / 1.8–2.5 |
| InpRsiPeriod | 7 | 5–14 |
| InpRsiBuyLevel / InpRsiSellLevel | 25 / 75 | 15–35 / 65–85 (symétriques) |
| InpAtrMinPips / InpAtrMaxPips | 0.8 / 6.0 | 0.5–1.5 / 4–10 |
| InpSLMult | 1.5 | 1.0–2.5 |
| InpTPMult | 1.2 | 0.8–2.0 |
| InpBETrigger | 0.6 | 0.4–1.0 |
| InpMaxBarsInTrade | 20 | 10–40 |
| InpSessionStartGMT / EndGMT | 12 / 16 | 7–13 / 15–17 |
| InpRiskPercent | 0.5 | **ne pas optimiser** (0.25–1.0) |
| InpMaxSpreadPips | 1.2 | adapter au broker |
| InpCommissionPerLot | 7.0 | **valeur réelle de votre broker** |
| InpServerGMTOffset | 2 | décalage réel du serveur (souvent 2 l'hiver, 3 l'été) |

Optimisez au maximum 4 ou 5 paramètres à la fois. Choisissez une zone de paramètres stable, pas le pic isolé.

## Protocole de validation
1. **Backtest** en mode « Every tick based on real ticks » sur au moins 2 ans, avec la commission réelle (dans les paramètres de l'EA **et** dans les paramètres du testeur si le symbole personnalisé le permet).
2. **Optimisation** sur 70 % de la période avec le critère *Custom max* (fonction `OnTester`), puis **forward** sur les 30 % restants (option « Forward 1/3 » du testeur).
3. **Robustesse** :
   - relancez le test avec un spread fixe de +50 % ;
   - faites varier chaque paramètre de ±20 % : les résultats doivent rester positifs ;
   - testez les 3 paires avec les mêmes paramètres.
4. **Critères d'acceptation** : Profit Factor > 1.3, au moins 300 trades, Max DD equity < 15 %, forward cohérent avec l'in-sample.
5. **Démo** pendant 1 à 3 mois. Comparez le slippage et le spread réels avec le backtest.
6. **Réel** avec 0.25 % de risque au départ.

## Risques et limites
- **Coûts** : avec 2 pips d'ATR, un TP de 1.2×ATR fait environ 2.4 pips. Un spread de 1 pip plus la commission en mangent une grosse part. Un compte ECN/RAW est indispensable.
- **Filtre news** : il est inactif dans le testeur, car le calendrier n'y est pas disponible. Le backtest inclut donc des trades pendant les news, ce qui est pessimiste ou optimiste selon les cas.
- **Décalage GMT** : dans le testeur, il est fixe (`InpServerGMTOffset`) et ne suit pas l'heure d'été. Les sessions peuvent donc être décalées d'1 h une partie de l'année.
- **Break-even et trailing** : ils utilisent l'ATR courant, pas celui de l'entrée.
- **Drawdown max** : le plus haut d'equity est stocké dans une variable globale du terminal (`QSP_PEAK_<symbole>_<magic>`). Une fois l'EA désactivé, réactivez-le avec `InpResetPeakEquity = true`.
- **Régime de marché** : le mean-reversion souffre pendant les cassures fortes. Le filtre de tendance et le ratio ATR réduisent ce risque sans le supprimer.
