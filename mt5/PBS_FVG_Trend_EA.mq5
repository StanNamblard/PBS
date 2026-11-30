//+------------------------------------------------------------------+
//|                                             PBS_FVG_Trend_EA.mq5 |
//|                                                                  |
//|  Expert Advisor : tendance H1 (EMA 50/200) + Fair Value Gap H1   |
//|  + confirmation M5.                                              |
//|  Risque fixe en $ par paliers de capital, break-even à +1R,      |
//|  clôture partielle à +2R, trailing stop sur les swings M5,       |
//|  sortie sur inversion de tendance H1, TP de sécurité large.      |
//+------------------------------------------------------------------+
#property copyright   "PBS"
#property version     "2.00"
#property description "Tendance H1 (EMA 50/200) + FVG H1 + confirmation M5."
#property description "Risque fixe en $ par paliers de capital. BE à +1R, partiel à +2R,"
#property description "trailing derrière les swings M5, sortie sur inversion de tendance H1."

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| PARAMÈTRES MODIFIABLES                                           |
//+------------------------------------------------------------------+
input group "=== Tendance H1 ==="
input int    InpEmaFast           = 50;     // Période EMA rapide (H1)
input int    InpEmaSlow           = 200;    // Période EMA lente (H1)
input int    InpEmaSlopeBars      = 3;      // Nb de bougies H1 pour juger la pente de l'EMA rapide

input group "=== Fair Value Gap H1 ==="
input int    InpFvgLookback       = 24;     // FVG récent : nb de bougies H1 analysées
input double InpFvgRetracePct     = 70.0;   // Retracement minimum dans le FVG (%)
input double InpFvgMinSizeATR     = 0.20;   // Taille mini du FVG en multiple de l'ATR(14) H1
input double InpFvgMinSizePoints  = 0;      // Taille mini en points (si > 0, remplace le critère ATR)

input group "=== Confirmation M5 ==="
input int    InpConfirmBars       = 3;      // La bougie M5 doit casser le plus haut/bas des N bougies précédentes
input int    InpConfirmMaxDelay   = 6;      // Nb max de bougies M5 entre le retracement et la confirmation

input group "=== Gestion du trade ==="
input double InpSLBufferATR       = 0.20;   // Marge du stop loss en fraction de l'ATR(14) M5
input double InpBreakEvenR        = 1.0;    // Déclenchement du break-even (en R)
input double InpPartialR          = 2.0;    // Niveau de la clôture partielle (en R)
input double InpPartialPct        = 50.0;   // % de la position clôturé au niveau partiel
input double InpSafetyTP_R        = 6.0;    // Take profit de sécurité (en R, 0 = aucun)
input int    InpSwingStrength     = 2;      // Trailing : nb de bougies M5 de chaque côté pour valider un creux/sommet
input bool   InpCloseOnTrendFlip  = true;   // Fermer la position si les EMA H1 se croisent contre elle
input int    InpSlippagePoints    = 20;     // Glissement maximum accepté (points)

input group "=== Conditions de marché ==="
input int    InpSessionStartHour  = 7;      // Heure de début de session (heure serveur, 0-23)
input int    InpSessionEndHour    = 20;     // Heure de fin de session (heure serveur, 0-23, exclue)
input int    InpMaxSpreadPoints   = 30;     // Spread maximum (points)

input group "=== Limites journalières et capital ==="
input int    InpMaxTradesPerDay   = 3;      // Nb de trades par jour par défaut (dépassable si journée positive)
input int    InpMaxLossesPerDay   = 2;      // Nb max de pertes par jour (arrêt de la journée)
input double InpProfitProtectPct  = 50.0;   // Protection des gains : arrêt si profit du jour < X% du plus haut du jour
input double InpMinCapital        = 20.0;   // Capital minimum : arrêt total en dessous

input group "=== Divers ==="
input ulong  InpMagic             = 20261130; // Numéro magique
input bool   InpVerboseLog        = true;     // Journaliser aussi les refus "pas de tendance / pas de FVG"

//+------------------------------------------------------------------+
//| PALIERS DE RISQUE (capital atteint -> risque en $ par trade)     |
//+------------------------------------------------------------------+
double TIER_CAPITAL[12] = {50, 100, 150, 300, 750, 1500, 15000, 45000, 100000, 250000, 500000, 1000000};
double TIER_RISK[12]    = { 5,  10,  15,  30,  75,  150,   300,   600,   1000,   2500,   5000,   10000};

//+------------------------------------------------------------------+
//| STRUCTURES                                                       |
//+------------------------------------------------------------------+
// Un Fair Value Gap H1 candidat
struct FvgZone
{
   int      dir;       // +1 = haussier (achat), -1 = baissier (vente)
   double   top;       // borne haute du FVG
   double   bottom;    // borne basse du FVG
   datetime midTime;   // heure d'ouverture de la bougie centrale (identifiant unique du FVG)
   datetime formEnd;   // heure de clôture de la 3e bougie (FVG confirmé)
   int      ageBars;   // ancienneté en bougies H1
   double   extreme;   // mèche extrême du retracement M5
   string   reason;    // explication (refus ou validation)
};

// État de la position en cours (le robot n'a qu'une position à la fois)
struct PosState
{
   ulong  id;           // identifiant de la position
   double initRisk;     // distance initiale entrée -> SL (= 1R en prix)
   double initVolume;   // volume initial
   bool   beDone;       // break-even effectué
   bool   partialDone;  // étape de clôture partielle traitée
   bool   trailing;     // trailing stop actif
};

//+------------------------------------------------------------------+
//| VARIABLES GLOBALES                                               |
//+------------------------------------------------------------------+
CTrade   g_trade;
int      g_hEmaFast   = INVALID_HANDLE;
int      g_hEmaSlow   = INVALID_HANDLE;
int      g_hAtrH1     = INVALID_HANDLE;
int      g_hAtrM5     = INVALID_HANDLE;
datetime g_lastM5Bar  = 0;
bool     g_stopped    = false;
datetime g_tradedTime[];          // FVG déjà tradés (heure de la bougie centrale)
int      g_tradedDir[];           // ... et leur direction
PosState g_pos;
string   g_exitReason = "";       // raison d'une sortie décidée par le robot (pour le journal)

//+------------------------------------------------------------------+
//| OUTILS DE JOURNAL                                                |
//+------------------------------------------------------------------+
void Log(const string msg)
{
   Print(msg);
}

void LogInfo(const string msg)
{
   if(InpVerboseLog)
      Print(msg);
}

string DirStr(const int dir)
{
   return (dir > 0 ? "ACHAT" : "VENTE");
}

string Px(const double price)
{
   return DoubleToString(price, _Digits);
}

string Cur()
{
   return AccountInfoString(ACCOUNT_CURRENCY);
}

//+------------------------------------------------------------------+
//| GESTION DU RISQUE : montant en $ selon le palier de capital      |
//| On ne passe au palier supérieur que lorsqu'il est atteint, et on |
//| redescend automatiquement si le capital repasse sous un palier.  |
//| Entre le capital minimum (20 $) et 50 $, on utilise le 1er palier|
//+------------------------------------------------------------------+
double GetRiskMoney(double &balance)
{
   balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double risk = TIER_RISK[0];
   for(int i = 0; i < ArraySize(TIER_CAPITAL); i++)
   {
      if(balance >= TIER_CAPITAL[i])
         risk = TIER_RISK[i];
      else
         break;
   }
   return risk;
}

//+------------------------------------------------------------------+
//| Arrondi d'un prix au pas de cotation du symbole                  |
//+------------------------------------------------------------------+
double NormalizePrice(const double price)
{
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0)
      return NormalizeDouble(price, _Digits);
   return NormalizeDouble(MathRound(price / ts) * ts, _Digits);
}

//+------------------------------------------------------------------+
//| Nombre de décimales du pas de volume (0.01 -> 2, 0.1 -> 1 ...)   |
//+------------------------------------------------------------------+
int VolumeDigits(const double step)
{
   int    d = 0;
   double s = step;
   while(d < 8 && MathAbs(s - MathRound(s)) > 1e-8)
   {
      s *= 10.0;
      d++;
   }
   return d;
}

//+------------------------------------------------------------------+
//| Arrondi d'un volume vers le bas au pas de volume du broker       |
//+------------------------------------------------------------------+
double NormalizeVolumeDown(const double vol)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0)
      step = 0.01;
   double v = MathFloor(vol / step + 1e-7) * step;
   return NormalizeDouble(v, VolumeDigits(step));
}

//+------------------------------------------------------------------+
//| CALCUL DU LOT                                                    |
//| Le lot est calculé pour que la perte au stop loss soit égale au  |
//| risque du palier. OrderCalcProfit gère toutes les conversions    |
//| (forex, or, indices, devise du compte). Renvoie 0 si refus.      |
//+------------------------------------------------------------------+
double CalcLot(const bool isBuy, const double entry, const double sl,
               const double riskMoney, double &lossPerLot, string &why)
{
   lossPerLot = 0.0;
   double p   = 0.0;

   // 1) Méthode principale : perte exacte pour 1 lot entre l'entrée et le SL
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, p))
      lossPerLot = MathAbs(p);

   // 2) Méthode de secours : valeur du tick
   if(lossPerLot <= 0.0)
   {
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tv <= 0.0)
         tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tv > 0.0 && ts > 0.0)
         lossPerLot = MathAbs(entry - sl) / ts * tv;
   }

   if(lossPerLot <= 0.0)
   {
      why = "impossible de calculer la valeur du point pour " + _Symbol;
      return 0.0;
   }

   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lot    = NormalizeVolumeDown(riskMoney / lossPerLot);

   // Le lot minimum du broker dépasse le risque autorisé -> pas de trade
   if(lot < minLot - 1e-9)
   {
      why = StringFormat("le lot minimum du broker (%.2f) risquerait %.2f %s, plus que le risque autorisé de %.2f %s",
                         minLot, minLot * lossPerLot, Cur(), riskMoney, Cur());
      return 0.0;
   }

   if(maxLot > 0.0 && lot > maxLot)
      lot = NormalizeVolumeDown(maxLot);

   return lot;
}

//+------------------------------------------------------------------+
//| QUESTION 1 : tendance H1                                         |
//| +1 = EMA rapide > EMA lente ET EMA rapide en hausse              |
//| -1 = EMA rapide < EMA lente ET EMA rapide en baisse              |
//|  0 = pas claire. Calcul sur bougies H1 clôturées uniquement.     |
//+------------------------------------------------------------------+
bool GetTrend(int &trend, double &emaF, double &emaS)
{
   double f[], s[];
   ArraySetAsSeries(f, true);
   ArraySetAsSeries(s, true);
   int n = InpEmaSlopeBars + 1;
   if(CopyBuffer(g_hEmaFast, 0, 1, n, f) != n)
      return false;
   if(CopyBuffer(g_hEmaSlow, 0, 1, n, s) != n)
      return false;

   emaF  = f[0];
   emaS  = s[0];
   trend = 0;
   if(f[0] > s[0] && f[0] > f[n - 1])
      trend = 1;
   else if(f[0] < s[0] && f[0] < f[n - 1])
      trend = -1;
   return true;
}

//+------------------------------------------------------------------+
//| FVG déjà tradés : recherche / mémorisation / rechargement        |
//+------------------------------------------------------------------+
bool IsFvgTraded(const datetime t, const int dir)
{
   for(int i = 0; i < ArraySize(g_tradedTime); i++)
      if(g_tradedTime[i] == t && g_tradedDir[i] == dir)
         return true;
   return false;
}

void MarkFvgTraded(const datetime t, const int dir)
{
   if(IsFvgTraded(t, dir))
      return;
   int n = ArraySize(g_tradedTime);
   ArrayResize(g_tradedTime, n + 1);
   ArrayResize(g_tradedDir, n + 1);
   g_tradedTime[n] = t;
   g_tradedDir[n]  = dir;
}

// Au démarrage : relit l'historique (commentaire "PBS FVG|heure|B/S")
// pour ne jamais retrader un FVG après un redémarrage du terminal.
void LoadTradedFvgFromHistory()
{
   datetime now = TimeCurrent();
   if(!HistorySelect(now - 7 * 86400, now + 86400))
      return;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != (long)InpMagic)
         continue;
      if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN)
         continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol)
         continue;
      string parts[];
      if(StringSplit(HistoryDealGetString(d, DEAL_COMMENT), '|', parts) == 3 && parts[0] == "PBS FVG")
         MarkFvgTraded((datetime)StringToInteger(parts[1]), parts[2] == "B" ? 1 : -1);
   }
   if(ArraySize(g_tradedTime) > 0)
      PrintFormat("Historique : %d FVG déjà tradé(s) rechargé(s).", ArraySize(g_tradedTime));
}

//+------------------------------------------------------------------+
//| QUESTION 2 : recherche des FVG H1 valides dans le sens tendance  |
//| Renvoie le nombre de candidats (du plus récent au plus ancien),  |
//| ou -1 si les données ne sont pas encore disponibles.             |
//+------------------------------------------------------------------+
int FindFvgCandidates(const int trend, FvgZone &out[], string &why)
{
   int need = InpFvgLookback + 3;
   MqlRates h1[];
   ArraySetAsSeries(h1, true);
   if(CopyRates(_Symbol, PERIOD_H1, 0, need, h1) != need)
      return -1;

   double atr[];
   ArraySetAsSeries(atr, true);
   if(CopyBuffer(g_hAtrH1, 0, 1, 1, atr) != 1)
      return -1;

   double minSize = (InpFvgMinSizePoints > 0 ? InpFvgMinSizePoints * _Point : InpFvgMinSizeATR * atr[0]);

   int nSmall = 0, nInval = 0, nTraded = 0, nContra = 0, n = 0;
   ArrayResize(out, 0);

   // Bougies H1 clôturées : index 1 = dernière clôturée.
   // Le FVG est formé par 3 bougies : [i+2] (ancienne), [i+1] (centrale), [i] (récente).
   for(int i = 1; i <= InpFvgLookback && i + 2 < need; i++)
   {
      int    dir = 0;
      double top = 0.0, bot = 0.0;

      if(h1[i].low > h1[i + 2].high)        // FVG haussier : trou entre le haut de [i+2] et le bas de [i]
      {
         dir = 1;
         bot = h1[i + 2].high;
         top = h1[i].low;
      }
      else if(h1[i].high < h1[i + 2].low)   // FVG baissier : trou entre le haut de [i] et le bas de [i+2]
      {
         dir = -1;
         top = h1[i + 2].low;
         bot = h1[i].high;
      }
      if(dir == 0)
         continue;

      // Jamais contre la tendance H1
      if(dir != trend)
      {
         nContra++;
         continue;
      }

      // Taille minimale
      if(top - bot < minSize)
      {
         nSmall++;
         continue;
      }

      // Invalidation : une clôture H1 au-delà du FVG après sa formation
      bool inval = false;
      for(int k = 1; k < i; k++)
      {
         if(dir > 0 && h1[k].close < bot) { inval = true; break; }
         if(dir < 0 && h1[k].close > top) { inval = true; break; }
      }
      if(inval)
      {
         nInval++;
         continue;
      }

      // Déjà tradé
      if(IsFvgTraded(h1[i + 1].time, dir))
      {
         nTraded++;
         continue;
      }

      ArrayResize(out, n + 1);
      out[n].dir     = dir;
      out[n].top     = top;
      out[n].bottom  = bot;
      out[n].midTime = h1[i + 1].time;
      out[n].formEnd = h1[i].time + PeriodSeconds(PERIOD_H1);
      out[n].ageBars = i;
      out[n].extreme = 0.0;
      out[n].reason  = "";
      n++;
   }

   why = StringFormat("%d trop petit(s) (mini %s), %d invalidé(s), %d déjà tradé(s), %d contre-tendance ignoré(s)",
                      nSmall, DoubleToString(minSize, _Digits), nInval, nTraded, nContra);
   return n;
}

//+------------------------------------------------------------------+
//| QUESTIONS 3 et 4 : retracement >= X% dans le FVG puis bougie M5  |
//| de confirmation (dans le sens de la tendance, qui casse le plus  |
//| haut/bas des N bougies précédentes, juste après le retracement). |
//| m5[] est en série : index 0 = bougie en cours, 1 = dernière close|
//+------------------------------------------------------------------+
bool CheckRetraceAndConfirm(FvgZone &z, const MqlRates &m5[], const int cnt)
{
   // Bougies M5 clôturées depuis la formation du FVG : index 1 .. firstIdx
   int firstIdx = -1;
   for(int j = 1; j < cnt; j++)
   {
      if(m5[j].time >= z.formEnd)
         firstIdx = j;
      else
         break;
   }
   if(firstIdx < 1)
   {
      z.reason = "aucune bougie M5 clôturée depuis la formation du FVG";
      return false;
   }

   double size  = z.top - z.bottom;
   double level = (z.dir > 0 ? z.top - size * InpFvgRetracePct / 100.0
                             : z.bottom + size * InpFvgRetracePct / 100.0);

   // Recherche du retracement le plus récent et de la mèche extrême
   int    touch   = -1;
   double extreme = (z.dir > 0 ? DBL_MAX : -DBL_MAX);
   for(int j = 1; j <= firstIdx; j++)
   {
      if(z.dir > 0)
      {
         extreme = MathMin(extreme, m5[j].low);
         if(touch < 0 && m5[j].low <= level)
            touch = j;
      }
      else
      {
         extreme = MathMax(extreme, m5[j].high);
         if(touch < 0 && m5[j].high >= level)
            touch = j;
      }
   }
   double depth = (z.dir > 0 ? (z.top - extreme) / size * 100.0 : (extreme - z.bottom) / size * 100.0);
   if(depth < 0.0)
      depth = 0.0;

   // Q3 : retracement suffisant ?
   if(touch < 0)
   {
      z.reason = StringFormat("Q3 NON : retracement max %.0f%% < %.0f%% requis (niveau %s)",
                              depth, InpFvgRetracePct, Px(level));
      return false;
   }

   // Q4 : confirmation "juste après" le retracement
   if(touch - 1 > InpConfirmMaxDelay)
   {
      z.reason = StringFormat("Q3 OUI (%.0f%%) mais Q4 NON : dernier contact il y a %d bougies M5 (> %d), confirmation manquée",
                              depth, touch - 1, InpConfirmMaxDelay);
      return false;
   }
   if(cnt < InpConfirmBars + 2)
   {
      z.reason = "pas assez de bougies M5";
      return false;
   }

   MqlRates c   = m5[1];
   double   ref = (z.dir > 0 ? -DBL_MAX : DBL_MAX);
   for(int j = 2; j <= InpConfirmBars + 1; j++)
      ref = (z.dir > 0 ? MathMax(ref, m5[j].high) : MathMin(ref, m5[j].low));

   bool dirOk  = (z.dir > 0 ? c.close > c.open : c.close < c.open);
   bool breakk = (z.dir > 0 ? c.close > ref : c.close < ref);
   bool inside = (z.dir > 0 ? c.close > z.bottom : c.close < z.top);

   if(!dirOk)
   {
      z.reason = StringFormat("Q3 OUI (%.0f%%) mais Q4 NON : la dernière bougie M5 n'est pas %s",
                              depth, z.dir > 0 ? "haussière" : "baissière");
      return false;
   }
   if(!breakk)
   {
      z.reason = StringFormat("Q3 OUI (%.0f%%) mais Q4 NON : clôture %s ne casse pas le %s des %d bougies précédentes (%s)",
                              depth, Px(c.close), z.dir > 0 ? "plus haut" : "plus bas", InpConfirmBars, Px(ref));
      return false;
   }
   if(!inside)
   {
      z.reason = StringFormat("Q3 OUI mais Q4 NON : la clôture M5 %s est au-delà du FVG", Px(c.close));
      return false;
   }

   z.extreme = extreme;
   z.reason  = StringFormat("retracement %.0f%% (niveau %s), confirmation M5 : clôture %s casse %s",
                            depth, Px(level), Px(c.close), Px(ref));
   return true;
}

//+------------------------------------------------------------------+
//| Session de trading (heure serveur). Début == fin -> 24h/24       |
//+------------------------------------------------------------------+
bool InSession(const int hour)
{
   if(InpSessionStartHour == InpSessionEndHour)
      return true;
   if(InpSessionStartHour < InpSessionEndHour)
      return (hour >= InpSessionStartHour && hour < InpSessionEndHour);
   return (hour >= InpSessionStartHour || hour < InpSessionEndHour);   // session à cheval sur minuit
}

double SpreadPoints()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return (ask - bid) / _Point;
}

//+------------------------------------------------------------------+
//| Nombre de positions ouvertes par ce robot (tous symboles)        |
//+------------------------------------------------------------------+
int CountMyPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) == (long)InpMagic)
         n++;
   }
   return n;
}

bool PositionStillOpen(const ulong posId)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      if((ulong)PositionGetInteger(POSITION_IDENTIFIER) == posId)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| STATISTIQUES DU JOUR (heure serveur), tous symboles du robot     |
//| trades = entrées du jour, losses = positions clôturées en perte, |
//| net = résultat net réalisé, peak = plus haut profit net du jour  |
//+------------------------------------------------------------------+
void GetDailyStats(int &trades, int &losses, double &net, double &peak)
{
   trades = 0;
   losses = 0;
   net    = 0.0;
   peak   = 0.0;

   datetime now  = TimeCurrent();
   datetime day0 = (datetime)((long)now - ((long)now % 86400));
   if(!HistorySelect(day0, now + 86400))
      return;

   ulong lossIds[];
   int   nl    = 0;
   int   total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != (long)InpMagic)
         continue;

      ENUM_DEAL_ENTRY e = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      double res = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP)
                 + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);

      if(e == DEAL_ENTRY_IN)
      {
         trades++;
         net += res;   // commission d'entrée éventuelle
      }
      else if(e == DEAL_ENTRY_OUT || e == DEAL_ENTRY_OUT_BY || e == DEAL_ENTRY_INOUT)
      {
         net += res;
         // Une perte = une position sortie avec un résultat brut négatif (un BE n'est pas une perte)
         if(HistoryDealGetDouble(d, DEAL_PROFIT) < 0.0)
         {
            ulong pid  = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
            bool  seen = false;
            for(int k = 0; k < nl; k++)
               if(lossIds[k] == pid) { seen = true; break; }
            if(!seen)
            {
               ArrayResize(lossIds, nl + 1);
               lossIds[nl++] = pid;
               losses++;
            }
         }
      }
      if(net > peak)
         peak = net;
   }
}

//+------------------------------------------------------------------+
//| LIMITES JOURNALIÈRES                                             |
//| - 2 pertes -> arrêt de la journée (dans tous les cas)            |
//| - profit du jour < 50% du plus haut du jour -> arrêt (protection)|
//| - 3 trades par défaut, illimité tant que la journée est positive |
//+------------------------------------------------------------------+
bool DailyLimitsOk(string &why)
{
   int    trades, losses;
   double net, peak;
   GetDailyStats(trades, losses, net, peak);

   string stats = StringFormat("[jour : %d trade(s), %d perte(s), net %.2f %s, plus haut %.2f %s]",
                               trades, losses, net, Cur(), peak, Cur());

   if(losses >= InpMaxLossesPerDay)
   {
      why = StringFormat("%d pertes atteintes aujourd'hui, arrêt jusqu'à demain %s", losses, stats);
      return false;
   }
   if(peak > 0.0 && net < peak * InpProfitProtectPct / 100.0)
   {
      why = StringFormat("protection des gains : profit du jour retombé sous %.0f%% du plus haut, arrêt jusqu'à demain %s",
                         InpProfitProtectPct, stats);
      return false;
   }
   if(trades >= InpMaxTradesPerDay && net <= 0.0)
   {
      why = StringFormat("%d trades déjà pris et journée non positive, arrêt jusqu'à demain %s", trades, stats);
      return false;
   }
   why = stats;
   return true;
}

//+------------------------------------------------------------------+
//| QUESTION 5 : conditions de marché                                |
//+------------------------------------------------------------------+
bool MarketConditionsOk(string &why)
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(!InSession(dt.hour))
   {
      why = StringFormat("hors session (%02dh, session %02dh-%02dh)", dt.hour, InpSessionStartHour, InpSessionEndHour);
      return false;
   }

   double sp = SpreadPoints();
   if(sp > InpMaxSpreadPoints)
   {
      why = StringFormat("spread trop élevé (%.0f > %d points)", sp, InpMaxSpreadPoints);
      return false;
   }

   if(CountMyPositions() > 0)
   {
      why = "une position est déjà ouverte (maximum 1)";
      return false;
   }

   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(bal < InpMinCapital)
   {
      why = StringFormat("capital %.2f %s sous le minimum de %.2f", bal, Cur(), InpMinCapital);
      return false;
   }

   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
   {
      why = "trading automatique désactivé dans le terminal";
      return false;
   }

   string dl;
   if(!DailyLimitsOk(dl))
   {
      why = dl;
      return false;
   }
   why = dl;
   return true;
}

//+------------------------------------------------------------------+
//| Distance minimale broker (stops level / freeze level) respectée ?|
//+------------------------------------------------------------------+
bool StopDistanceOk(const bool isBuy, const double newSl, const MqlTick &tick)
{
   long   stopsLv  = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long   freezeLv = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double lvl      = (double)(stopsLv > freezeLv ? stopsLv : freezeLv) * _Point;
   if(isBuy)
      return (tick.bid - newSl > lvl);
   return (newSl - tick.ask > lvl);
}

//+------------------------------------------------------------------+
//| ENTRÉE EN POSITION                                               |
//+------------------------------------------------------------------+
void OpenTrade(FvgZone &z, const string tag)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick))
   {
      Log(tag + "REFUS | prix indisponible");
      return;
   }

   bool   isBuy  = (z.dir > 0);
   double entry  = (isBuy ? tick.ask : tick.bid);
   double spread = tick.ask - tick.bid;

   double atr[];
   ArraySetAsSeries(atr, true);
   if(CopyBuffer(g_hAtrM5, 0, 1, 1, atr) != 1)
   {
      Log(tag + "REFUS | ATR M5 indisponible");
      return;
   }
   double buf = InpSLBufferATR * atr[0];

   // Stop loss : au-delà du FVG, ou de la mèche extrême du retracement si elle va plus loin, + marge.
   // Pour une vente, le SL est déclenché sur l'ASK : on ajoute le spread.
   double sl = (isBuy ? MathMin(z.bottom, z.extreme) - buf
                      : MathMax(z.top, z.extreme) + buf + spread);
   sl = NormalizePrice(sl);

   double dist = (isBuy ? entry - sl : sl - entry);
   if(dist <= 0.0)
   {
      Log(tag + "REFUS | stop loss incohérent (le prix est déjà au-delà du SL calculé " + Px(sl) + ")");
      return;
   }
   double stopsLvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(dist <= stopsLvl)
   {
      Log(tag + "REFUS | stop loss trop proche (distance minimale du broker)");
      return;
   }

   // Take profit de sécurité très large (si le robot est déconnecté)
   double tp = 0.0;
   if(InpSafetyTP_R > 0.0)
      tp = NormalizePrice(isBuy ? entry + InpSafetyTP_R * dist : entry - InpSafetyTP_R * dist);

   // Lot selon le palier de risque
   double bal;
   double risk = GetRiskMoney(bal);
   double lossPerLot;
   string lotWhy;
   double lot = CalcLot(isBuy, entry, sl, risk, lossPerLot, lotWhy);
   if(lot <= 0.0)
   {
      Log(tag + "REFUS | " + lotWhy);
      return;
   }

   // Marge suffisante ?
   double margin = 0.0;
   if(OrderCalcMargin(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lot, entry, margin)
      && margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
   {
      Log(tag + StringFormat("REFUS | marge insuffisante (%.2f requis, %.2f libre)", margin, AccountInfoDouble(ACCOUNT_MARGIN_FREE)));
      return;
   }

   string comment = "PBS FVG|" + IntegerToString((long)z.midTime) + "|" + (isBuy ? "B" : "S");
   bool   ok      = (isBuy ? g_trade.Buy(lot, _Symbol, entry, sl, tp, comment)
                           : g_trade.Sell(lot, _Symbol, entry, sl, tp, comment));
   uint   rc      = g_trade.ResultRetcode();

   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL || rc == TRADE_RETCODE_PLACED))
   {
      MarkFvgTraded(z.midTime, z.dir);
      g_pos.id = 0;   // forcera le rechargement de l'état de la position
      Log(tag + StringFormat("ENTRÉE %s | %.2f lots @ %s | SL %s | TP sécurité %s (%.1fR) | risque %.2f %s (palier capital %.2f) | FVG H1 [%s - %s] formé il y a %dh | %s",
                             DirStr(z.dir), lot, Px(entry), Px(sl), Px(tp), InpSafetyTP_R,
                             lot * lossPerLot, Cur(), bal, Px(z.bottom), Px(z.top), z.ageBars, z.reason));
   }
   else
   {
      Log(tag + StringFormat("ÉCHEC de l'ordre %s : code %u (%s)", DirStr(z.dir), rc, g_trade.ResultRetcodeDescription()));
   }
}

//+------------------------------------------------------------------+
//| Recharge l'état d'une position (risque initial, volume initial,  |
//| partiel déjà fait...) à partir de l'historique. Utile après un   |
//| redémarrage du terminal.                                         |
//+------------------------------------------------------------------+
void LoadPosState(const ulong posId, const bool isBuy, const double open,
                  const double sl, const double tp, const double curVol)
{
   if(g_pos.id == posId)
      return;

   g_pos.id          = posId;
   g_pos.initRisk    = 0.0;
   g_pos.initVolume  = curVol;
   g_pos.beDone      = false;
   g_pos.partialDone = false;
   g_pos.trailing    = false;

   if(HistorySelectByPosition(posId))
   {
      int nd = HistoryDealsTotal();
      for(int i = 0; i < nd; i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         ENUM_DEAL_ENTRY e = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
         if(e == DEAL_ENTRY_OUT || e == DEAL_ENTRY_OUT_BY)
            g_pos.partialDone = true;   // une clôture partielle a déjà eu lieu
      }
      // L'ordre d'ouverture a pour ticket l'identifiant de la position : on y lit le SL d'origine
      if(HistoryOrderSelect(posId))
      {
         double osl = HistoryOrderGetDouble(posId, ORDER_SL);
         if(osl > 0.0)
            g_pos.initRisk = MathAbs(open - osl);
         double iv = HistoryOrderGetDouble(posId, ORDER_VOLUME_INITIAL);
         if(iv > 0.0)
            g_pos.initVolume = iv;
      }
   }

   // Secours : déduit 1R du TP de sécurité, sinon du SL actuel
   if(g_pos.initRisk <= 0.0 && tp > 0.0 && InpSafetyTP_R > 0.0)
      g_pos.initRisk = MathAbs(tp - open) / InpSafetyTP_R;
   if(g_pos.initRisk <= 0.0 && sl > 0.0)
      g_pos.initRisk = MathAbs(open - sl);

   if(sl > 0.0 && ((isBuy && sl >= open) || (!isBuy && sl <= open)))
      g_pos.beDone = true;
   if(curVol < g_pos.initVolume - 1e-9)
      g_pos.partialDone = true;
   if(g_pos.partialDone)
      g_pos.trailing = true;
}

//+------------------------------------------------------------------+
//| GESTION À CHAQUE TICK : break-even (+1R) et partiel (+2R)        |
//+------------------------------------------------------------------+
void ManagePositionTick()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;

      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double vol   = PositionGetDouble(POSITION_VOLUME);
      ulong  id    = (ulong)PositionGetInteger(POSITION_IDENTIFIER);

      LoadPosState(id, isBuy, open, sl, tp, vol);
      if(g_pos.initRisk <= 0.0)
         continue;

      MqlTick tick;
      if(!SymbolInfoTick(_Symbol, tick))
         continue;
      double price = (isBuy ? tick.bid : tick.ask);
      double gainR = (isBuy ? price - open : open - price) / g_pos.initRisk;

      // --- Break-even à +1R : SL au prix d'entrée ---
      if(!g_pos.beDone && gainR >= InpBreakEvenR)
      {
         double newSl = NormalizePrice(open);
         if(StopDistanceOk(isBuy, newSl, tick))
         {
            if(g_trade.PositionModify(tk, newSl, tp))
            {
               g_pos.beDone = true;
               sl = newSl;
               Log(StringFormat("BREAK-EVEN | position #%I64u à +%.2fR : SL déplacé au prix d'entrée %s", id, gainR, Px(newSl)));
            }
            else
               Log(StringFormat("BREAK-EVEN échoué #%I64u : %s", id, g_trade.ResultRetcodeDescription()));
         }
      }

      // --- Clôture partielle à +2R ---
      if(!g_pos.partialDone && gainR >= InpPartialR)
      {
         double minLot   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double closeVol = NormalizeVolumeDown(vol * InpPartialPct / 100.0);
         double rest     = vol - closeVol;

         if(closeVol < minLot - 1e-9 || rest < minLot - 1e-9)
         {
            g_pos.partialDone = true;
            g_pos.trailing    = true;
            Log(StringFormat("PARTIEL impossible #%I64u : lot %.2f trop petit pour être divisé, on garde toute la position. Trailing stop activé.",
                             id, vol));
         }
         else
         {
            g_exitReason = StringFormat("clôture partielle de %.0f%% à +%.1fR pour sécuriser du gain", InpPartialPct, InpPartialR);
            if(g_trade.PositionClosePartial(tk, closeVol))
            {
               g_pos.partialDone = true;
               g_pos.trailing    = true;
               Log(StringFormat("PARTIEL #%I64u : %.2f lots clôturés à +%.2fR, %.2f lots restants suivis par trailing stop",
                                id, closeVol, gainR, rest));
            }
            else
            {
               g_exitReason = "";
               Log(StringFormat("PARTIEL échoué #%I64u : %s", id, g_trade.ResultRetcodeDescription()));
            }
         }
      }
      return;   // une seule position gérée (maximum 1)
   }
}

//+------------------------------------------------------------------+
//| Dernier creux (achat) ou sommet (vente) M5 confirmé              |
//| = bougie dont le bas (haut) est plus bas (haut) que les N        |
//| bougies de chaque côté.                                          |
//+------------------------------------------------------------------+
bool FindLastSwing(const bool isBuy, double &price, datetime &when)
{
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, PERIOD_M5, 1, 100, r);   // index 0 = dernière bougie clôturée
   int s = MathMax(1, InpSwingStrength);
   if(n < 2 * s + 1)
      return false;

   for(int k = s; k < n - s; k++)
   {
      bool ok = true;
      for(int j = 1; j <= s && ok; j++)
      {
         if(isBuy)
         {
            if(r[k].low >= r[k - j].low || r[k].low >= r[k + j].low)
               ok = false;
         }
         else
         {
            if(r[k].high <= r[k - j].high || r[k].high <= r[k + j].high)
               ok = false;
         }
      }
      if(ok)
      {
         price = (isBuy ? r[k].low : r[k].high);
         when  = r[k].time;
         return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| GESTION À CHAQUE NOUVELLE BOUGIE M5 :                            |
//| sortie sur inversion de tendance H1, puis trailing stop          |
//+------------------------------------------------------------------+
void ManagePositionNewBar()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;

      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double vol   = PositionGetDouble(POSITION_VOLUME);
      ulong  id    = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      LoadPosState(id, isBuy, open, sl, tp, vol);

      // --- Inversion de tendance H1 (croisement EMA rapide / lente) ---
      if(InpCloseOnTrendFlip)
      {
         int    tr;
         double f, s;
         if(GetTrend(tr, f, s))
         {
            bool flip = (isBuy ? f < s : f > s);
            if(flip)
            {
               g_exitReason = StringFormat("inversion de tendance H1 : EMA%d (%s) %s EMA%d (%s)",
                                           InpEmaFast, Px(f), isBuy ? "passe sous" : "passe au-dessus de", InpEmaSlow, Px(s));
               if(!g_trade.PositionClose(tk))
               {
                  Log(StringFormat("FERMETURE échouée #%I64u : %s", id, g_trade.ResultRetcodeDescription()));
                  g_exitReason = "";
               }
               return;
            }
         }
      }

      // --- Trailing stop derrière le dernier creux / sommet M5 ---
      if(g_pos.trailing)
      {
         double   swing;
         datetime when;
         if(!FindLastSwing(isBuy, swing, when))
            return;

         double atr[];
         ArraySetAsSeries(atr, true);
         if(CopyBuffer(g_hAtrM5, 0, 1, 1, atr) != 1)
            return;
         MqlTick tick;
         if(!SymbolInfoTick(_Symbol, tick))
            return;

         double buf   = InpSLBufferATR * atr[0];
         double newSl = NormalizePrice(isBuy ? swing - buf : swing + buf + (tick.ask - tick.bid));
         bool   better = (isBuy ? newSl > sl + _Point * 0.5 : (sl <= 0.0 || newSl < sl - _Point * 0.5));

         if(better && StopDistanceOk(isBuy, newSl, tick))
         {
            if(g_trade.PositionModify(tk, newSl, tp))
               Log(StringFormat("TRAILING #%I64u : SL %s -> %s (derrière le %s M5 de %s à %s)",
                                id, Px(sl), Px(newSl), isBuy ? "creux" : "sommet",
                                TimeToString(when, TIME_DATE | TIME_MINUTES), Px(swing)));
            else
               Log(StringFormat("TRAILING échoué #%I64u : %s", id, g_trade.ResultRetcodeDescription()));
         }
      }
      return;
   }
}

//+------------------------------------------------------------------+
//| ANALYSE D'UNE NOUVELLE BOUGIE M5 : les 5 questions dans l'ordre  |
//| Renvoie false si les données ne sont pas prêtes (on réessaiera). |
//+------------------------------------------------------------------+
bool EvaluateNewBar(const datetime bar)
{
   // Gestion de la position en cours avant toute nouvelle analyse
   ManagePositionNewBar();

   string tag = "[M5 " + TimeToString(bar, TIME_DATE | TIME_MINUTES) + "] ";

   // ---------- Q1 : tendance H1 ----------
   int    trend;
   double f, s;
   if(!GetTrend(trend, f, s))
      return false;
   if(trend == 0)
   {
      LogInfo(tag + StringFormat("ATTENTE | Q1 NON : tendance H1 pas claire (EMA%d %s / EMA%d %s)",
                                 InpEmaFast, Px(f), InpEmaSlow, Px(s)));
      return true;
   }
   string tdir = (trend > 0 ? "haussière" : "baissière");

   // ---------- Q2 : FVG H1 dans le sens de la tendance ----------
   FvgZone cands[];
   string  q2why;
   int     nc = FindFvgCandidates(trend, cands, q2why);
   if(nc < 0)
      return false;
   if(nc == 0)
   {
      LogInfo(tag + "ATTENTE | Q1 OUI (tendance " + tdir + ") | Q2 NON : aucun FVG H1 exploitable (" + q2why + ")");
      return true;
   }

   // ---------- Q3 + Q4 : retracement puis confirmation M5 ----------
   int cntNeed = (InpFvgLookback + 2) * 12 + InpConfirmBars + 10;
   MqlRates m5[];
   ArraySetAsSeries(m5, true);
   int cnt = CopyRates(_Symbol, PERIOD_M5, 0, cntNeed, m5);
   if(cnt < InpConfirmBars + 3)
      return false;

   int    chosen = -1;
   string q34    = "";
   for(int c = 0; c < nc; c++)
   {
      if(CheckRetraceAndConfirm(cands[c], m5, cnt))
      {
         chosen = c;
         break;
      }
      q34 += StringFormat(" | FVG [%s-%s] (%dh) : %s", Px(cands[c].bottom), Px(cands[c].top), cands[c].ageBars, cands[c].reason);
   }
   if(chosen < 0)
   {
      LogInfo(tag + StringFormat("ATTENTE | Q1 OUI (tendance %s) | Q2 OUI (%d FVG)%s", tdir, nc, q34));
      return true;
   }

   // ---------- Q5 : conditions de marché ----------
   string why;
   if(!MarketConditionsOk(why))
   {
      Log(tag + StringFormat("REFUS | Setup %s valide (FVG [%s-%s], %s) mais Q5 NON : %s",
                             DirStr(cands[chosen].dir), Px(cands[chosen].bottom), Px(cands[chosen].top),
                             cands[chosen].reason, why));
      return true;
   }

   // ---------- Toutes les réponses sont OUI : entrée ----------
   OpenTrade(cands[chosen], tag);
   return true;
}

//+------------------------------------------------------------------+
//| Journal de chaque sortie (SL, TP, trailing, partiel, inversion)  |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;
   if(!HistoryDealSelect(trans.deal))
      return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != (long)InpMagic)
      return;

   ENUM_DEAL_ENTRY e = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(e != DEAL_ENTRY_OUT && e != DEAL_ENTRY_OUT_BY)
      return;

   ENUM_DEAL_REASON r   = (ENUM_DEAL_REASON)HistoryDealGetInteger(trans.deal, DEAL_REASON);
   ulong            pid = (ulong)HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   double res = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP)
              + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION) + HistoryDealGetDouble(trans.deal, DEAL_FEE);
   double vol   = HistoryDealGetDouble(trans.deal, DEAL_VOLUME);
   double price = HistoryDealGetDouble(trans.deal, DEAL_PRICE);

   string why;
   bool   known = (g_pos.id == pid);
   if(g_exitReason != "")
   {
      why          = g_exitReason;
      g_exitReason = "";
   }
   else if(r == DEAL_REASON_SL)
   {
      if(known && g_pos.trailing)
         why = "stop suiveur (trailing) touché";
      else if(known && g_pos.beDone)
         why = "stop au break-even touché";
      else
         why = "stop loss initial touché";
   }
   else if(r == DEAL_REASON_TP)
      why = "take profit de sécurité touché";
   else if(r == DEAL_REASON_SO)
      why = "stop out (marge insuffisante)";
   else if(r == DEAL_REASON_CLIENT || r == DEAL_REASON_MOBILE || r == DEAL_REASON_WEB)
      why = "fermeture manuelle";
   else
      why = "autre raison (" + EnumToString(r) + ")";

   Log(StringFormat("SORTIE #%I64u | %s | %.2f lots @ %s | résultat %.2f %s", pid, why, vol, Px(price), res, Cur()));

   // Position entièrement fermée : on réinitialise l'état et on affiche le bilan du jour
   if(!PositionStillOpen(pid))
   {
      if(known)
         g_pos.id = 0;
      string dl;
      bool   ok = DailyLimitsOk(dl);
      Log("BILAN " + dl + (ok ? "" : " -> " + "plus de nouveau trade aujourd'hui"));
   }
}

//+------------------------------------------------------------------+
//| INITIALISATION                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   // Contrôle des paramètres
   if(InpEmaFast <= 0 || InpEmaSlow <= 0 || InpEmaFast >= InpEmaSlow || InpEmaSlopeBars < 1)
   {
      Print("Paramètres EMA incorrects (EMA rapide < EMA lente, pente >= 1).");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpFvgRetracePct <= 0 || InpFvgRetracePct > 100 || InpFvgLookback < 1 || InpConfirmBars < 1)
   {
      Print("Paramètres FVG / confirmation incorrects.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpBreakEvenR <= 0 || InpPartialR <= 0 || InpPartialPct <= 0 || InpPartialPct >= 100)
   {
      Print("Paramètres de gestion du trade incorrects (partiel entre 0 et 100 %).");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpSessionStartHour < 0 || InpSessionStartHour > 23 || InpSessionEndHour < 0 || InpSessionEndHour > 23)
   {
      Print("Heures de session incorrectes (0-23).");
      return INIT_PARAMETERS_INCORRECT;
   }

   // Indicateurs (calculés sur H1 et M5 quel que soit le graphique)
   g_hEmaFast = iMA(_Symbol, PERIOD_H1, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   g_hEmaSlow = iMA(_Symbol, PERIOD_H1, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   g_hAtrH1   = iATR(_Symbol, PERIOD_H1, 14);
   g_hAtrM5   = iATR(_Symbol, PERIOD_M5, 14);
   if(g_hEmaFast == INVALID_HANDLE || g_hEmaSlow == INVALID_HANDLE ||
      g_hAtrH1 == INVALID_HANDLE || g_hAtrM5 == INVALID_HANDLE)
   {
      Print("Impossible de créer les indicateurs.");
      return INIT_FAILED;
   }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.LogLevel(LOG_LEVEL_ERRORS);

   g_pos.id     = 0;
   g_exitReason = "";
   g_lastM5Bar  = 0;
   g_stopped    = false;
   LoadTradedFvgFromHistory();

   double bal;
   double risk = GetRiskMoney(bal);
   PrintFormat("PBS FVG EA démarré sur %s | capital %.2f %s -> risque %.2f %s par trade | magic %I64u",
               _Symbol, bal, Cur(), risk, Cur(), InpMagic);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| DÉSINITIALISATION                                                |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_hEmaFast != INVALID_HANDLE) IndicatorRelease(g_hEmaFast);
   if(g_hEmaSlow != INVALID_HANDLE) IndicatorRelease(g_hEmaSlow);
   if(g_hAtrH1   != INVALID_HANDLE) IndicatorRelease(g_hAtrH1);
   if(g_hAtrM5   != INVALID_HANDLE) IndicatorRelease(g_hAtrM5);
}

//+------------------------------------------------------------------+
//| BOUCLE PRINCIPALE                                                |
//+------------------------------------------------------------------+
void OnTick()
{
   if(g_stopped)
      return;

   // Arrêt total si le capital passe sous le minimum
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(bal < InpMinCapital)
   {
      g_stopped = true;
      PrintFormat("ARRÊT TOTAL : capital %.2f %s sous le minimum de %.2f. Le robot se retire.", bal, Cur(), InpMinCapital);
      ExpertRemove();
      return;
   }

   // Gestion du trade à chaque tick (break-even, partiel)
   ManagePositionTick();

   // Analyse uniquement sur nouvelle bougie M5
   datetime bar = iTime(_Symbol, PERIOD_M5, 0);
   if(bar == 0 || bar == g_lastM5Bar)
      return;
   if(EvaluateNewBar(bar))
      g_lastM5Bar = bar;
}
//+------------------------------------------------------------------+
