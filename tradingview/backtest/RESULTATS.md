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
