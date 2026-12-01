# Backtest de la stratégie FVG (simulateur Python)

Données : 12 marchés (10 paires forex + or), nov. 2012 → mars 2022, bougies M15
(dépôt public ejtraderLabs/historical-data). Le contexte H1 / H4 est reconstruit à partir du M15.

Limites importantes :
- Exécution simulée en **M15** (pas de données M5 disponibles) : c'est une approximation du script M5.
- Spread déduit de chaque trade (1,2 à 3,5 pips selon le marché). Pas de commission en plus.
- Heures de session approximées (heure serveur du courtier ≈ heure de Paris + 1).
- IS = 2012-2017 (période de recherche), OOS = 2018-2022 (période de contrôle).

| Mode | Trades | % gagnants | Espérance / trade | Total | Facteur de profit | Drawdown max | Espérance OOS | Marchés positifs |
|---|---|---|---|---|---|---|---|---|
| Strict (règles d'origine) | 5 570 | 24,7 % | -0,12R | -668R | 0,80 | 682R | -0,12R | 1/12 |
| Équilibré | 12 686 | 24,2 % | -0,145R | -1 835R | 0,76 | 1 855R | -0,16R | 0/12 |
| Actif | 14 164 | 24,1 % | -0,14R | -1 966R | 0,77 | 1 982R | -0,16R | 0/12 |
| **Prudent** | 4 920 | 33,3 % | **-0,053R** | -261R | 0,93 | 326R | -0,057R | 4/12 |

Constats :
- Sans spread, la stratégie est proche de 0R par trade (pas d'avantage statistique) ; le spread la rend perdante.
- Ce qui réduit le plus les pertes : stops plus larges (le spread pèse moins), un seul retour par FVG,
  FVG H1 uniquement, pas de break-even à +1R.
- N'améliorent pas : FVG M15 en plus, retracement 30/70/100 %, pente EMA, filtre H4, cassure récente,
  TP 3R ou 10R, sessions restreintes.

Reproduire : `python3 sim.py` (fonctions `report(...)`), `python3 grid1.py`, `python3 grid2.py`.

## Mode « Cassure H1 » (suivi de tendance, `donch.py`)

Entrée à la clôture H1 au-delà du plus haut / bas des 50 bougies H1 précédentes, dans le sens EMA 50/200 H1 ;
stop initial et suiveur = clôture H1 ∓ 3 × ATR(14) H1 ; sortie à la clôture H1 au-delà du canal 20 bougies opposé.
24h/24, spread déduit.

| Marché | Trades | R moyen / trade |
|---|---|---|
| XAUUSD | 611 | +0,131 |
| GBPJPY | 661 | +0,075 |
| USDJPY | 673 | +0,036 |
| AUDJPY | 672 | +0,031 |
| GBPUSD | 673 | +0,022 |
| EURJPY | 660 | +0,007 |
| USDCHF | 644 | -0,019 |
| AUDUSD | 693 | -0,058 |
| EURUSD | 688 | -0,064 |
| USDCAD | 685 | -0,078 |
| EURGBP | 680 | -0,131 |
| EURCHF | 625 | -0,186 |

Panier or + JPY (XAUUSD, GBPJPY, USDJPY, AUDJPY, EURJPY) : 3 277 trades, +0,055R/trade, PF 1,13,
drawdown max 43R ; 1re moitié +0,081R, 2e moitié +0,029R.
Attention : ce panier a été choisi après avoir vu les résultats (biais de sélection) ; à confirmer en démo.

## Mode « Cassure M15 rapide » (or)

Canal M15 (entrée 100 bougies, sortie 40), stop initial et suiveur 3 × ATR(14) M15, entrée seulement dans le
sens EMA 50/200 H1. XAUUSD 2012-2022, spread déduit : 1 375 trades (≈ 12/mois), 36 % gagnants,
+0,079R/trade, +109R ; 1re moitié +0,143R, 2e moitié +0,016R.
Sans le filtre H1 (EMA M15) : 50/20 → -0,014R ; 100/40 → +0,019R ; 200/80 → +0,041R.
