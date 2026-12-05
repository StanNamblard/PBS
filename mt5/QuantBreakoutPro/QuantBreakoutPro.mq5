//+------------------------------------------------------------------+
//|                                             QuantBreakoutPro.mq5 |
//|   Cassure du range asiatique à l'ouverture de Londres (intraday) |
//|                                                                  |
//|   Rationnel : la volatilité forex est faible en session asiatique|
//|   puis s'élargit à l'ouverture de Londres (saisonnalité intraday |
//|   documentée). Les objectifs (15-40 pips) rendent les coûts      |
//|   faibles en proportion, contrairement au scalping M1.           |
//|                                                                  |
//|   AVERTISSEMENT : aucun résultat futur n'est garanti.            |
//+------------------------------------------------------------------+
#property copyright   "QuantBreakoutPro"
#property version     "1.00"
#property description "Cassure du range asiatique (London breakout) avec filtres ATR, tendance H1, spread, news."
#property description "Risque fixe en % du capital. Une position à la fois. Pas de martingale, pas de grid."

#include <Trade\Trade.mqh>

enum ENUM_DST_MODE
{
   DST_NONE = 0,   // Pas d'heure d'été
   DST_US   = 1,   // Heure d'été US (serveurs "New York close")
   DST_EU   = 2    // Heure d'été européenne
};

enum ENUM_SL_MODE
{
   SL_MID      = 0, // Milieu du range
   SL_OPPOSITE = 1  // Bord opposé du range
};

//+------------------------------------------------------------------+
//| PARAMÈTRES                                                       |
//+------------------------------------------------------------------+
input group "=== Général ==="
input long            InpMagic              = 260513;     // Magic Number
input string          InpComment            = "QBP";      // Commentaire des ordres
input ENUM_TIMEFRAMES InpSignalTF           = PERIOD_M5;  // Timeframe de cassure (clôture de bougie)

input group "=== Range asiatique (heures GMT) ==="
input int             InpRangeStartGMT      = 0;          // Début du range (GMT)
input int             InpRangeEndGMT        = 7;          // Fin du range (GMT, exclue)
input double          InpMinRangePips       = 10.0;       // Largeur minimale du range (pips)
input double          InpMaxRangePips       = 50.0;       // Largeur maximale du range (pips)
input double          InpRangeAtrMin        = 0.15;       // Range / ATR journalier minimum
input double          InpRangeAtrMax        = 0.60;       // Range / ATR journalier maximum
input int             InpAtrD1Period        = 14;         // Période ATR journalier

input group "=== Entrée ==="
input int             InpEntryStartGMT      = 7;          // Début de la fenêtre d'entrée (GMT)
input int             InpEntryEndGMT        = 11;         // Fin de la fenêtre d'entrée (GMT, exclue)
input double          InpBufferPips         = 2.0;        // Clôture au-delà du range de X pips
input double          InpMaxChaseFrac       = 0.5;        // Pas d'entrée si le prix est déjà à > X × range du bord
input bool            InpUseTrendFilter     = true;       // Cassure seulement dans le sens de l'EMA H1
input ENUM_TIMEFRAMES InpTrendTF            = PERIOD_H1;  // Timeframe de tendance
input int             InpTrendEma           = 200;        // Période EMA de tendance

input group "=== Sorties ==="
input ENUM_SL_MODE    InpSLMode             = SL_MID;     // Placement du Stop Loss
input double          InpMinSLPips          = 8.0;        // Stop Loss minimum (pips)
input double          InpMaxSLPips          = 35.0;       // Stop Loss maximum (pips) — sinon pas de trade
input double          InpRR                 = 1.5;        // Take Profit = SL x
input bool            InpUseBreakEven       = true;       // Activer le break-even
input double          InpBETriggerR         = 1.0;        // Break-even à +X R
input double          InpBEOffsetPips       = 1.0;        // Marge du break-even (pips)
input bool            InpUseTrailing        = false;      // Trailing stop après le déclenchement
input double          InpTrailR             = 1.0;        // Distance du trailing (en R)
input int             InpCloseHourGMT       = 18;         // Fermeture forcée des positions (GMT)

input group "=== Exécution & coûts ==="
input double          InpMaxSpreadPips      = 1.5;        // Spread maximum (pips)
input double          InpCommissionPerLot   = 7.0;        // Commission aller-retour par lot (devise du compte)
input double          InpMaxCostRatio       = 0.10;       // Coûts (spread + commission) / TP maximum
input int             InpMaxSlippagePoints  = 10;         // Slippage maximum (points)
input int             InpMaxRetries         = 3;          // Tentatives en cas de requote
input bool            InpSimCommissionTest  = true;       // Testeur : déduire la commission si le serveur n'en facture pas

input group "=== Heure du serveur ==="
input bool            InpAutoGMTOffset      = true;       // Détecter le décalage GMT du serveur (hors testeur)
input int             InpServerGMTOffset    = 2;          // Décalage GMT du serveur en HIVER (testeur / manuel)
input ENUM_DST_MODE   InpDstMode            = DST_US;     // Règle d'heure d'été du serveur (testeur / manuel)

input group "=== Filtre news (calendrier MQL5) ==="
input bool            InpUseNewsFilter      = true;       // Activer le filtre news (inactif dans le testeur)
input int             InpNewsBeforeMin      = 30;         // Minutes bloquées avant une news forte
input int             InpNewsAfterMin       = 30;         // Minutes bloquées après une news forte

input group "=== Gestion du risque ==="
input double          InpRiskPercent        = 0.5;        // Risque par trade (% du solde)
input int             InpMaxTradesPerDay    = 1;          // Trades max par jour (2 = autorise l'autre sens)
input double          InpMaxDailyLossPct    = 2.0;        // Perte journalière max (% du solde de début de journée)
input double          InpMaxDrawdownPct     = 15.0;       // Drawdown max depuis le plus haut d'equity (désactive l'EA)
input bool            InpResetPeakEquity    = false;      // Réinitialiser le plus haut d'equity au démarrage

input group "=== Affichage ==="
input bool            InpShowPanel          = true;       // Afficher le panneau d'information
input bool            InpDrawRange          = true;       // Dessiner le range sur le graphique
input bool            InpVerboseLog         = true;       // Journaliser les signaux rejetés

//+------------------------------------------------------------------+
//| VARIABLES GLOBALES                                               |
//+------------------------------------------------------------------+
CTrade   trade;

int      hAtrD1  = INVALID_HANDLE;
int      hEma    = INVALID_HANDLE;

double   gPip              = 0.0;
datetime gLastBarTime      = 0;
datetime gDayStart         = 0;
double   gDayStartBalance  = 0.0;

bool     gDailyHalted      = false;
string   gDailyReason      = "";
bool     gGlobalHalted     = false;
string   gGlobalReason     = "";

double   gTodayClosedPnl   = 0.0;
int      gTradesToday      = 0;
int      gLongsToday       = 0;
int      gShortsToday      = 0;
double   gCurrentDD        = 0.0;
datetime gLastStatsTime    = 0;

datetime gRangeDay         = 0;
bool     gRangeReady       = false;
bool     gRangeValid       = false;
double   gRangeHigh        = 0.0;
double   gRangeLow         = 0.0;
string   gRangeInfo        = "en attente";

string   gPeakGV           = "";
string   gLastReject       = "";

datetime gNewsCheckTime    = 0;
bool     gNewsBlocked      = false;
string   gNewsInfo         = "";

//+------------------------------------------------------------------+
//| OUTILS                                                           |
//+------------------------------------------------------------------+
bool GetBuf(const int handle, const int buffer, const int shift, double &val)
{
   double arr[1];
   if(CopyBuffer(handle, buffer, shift, 1, arr) != 1)
      return false;
   val = arr[0];
   return (val != EMPTY_VALUE);
}

void Log(const string msg)
{
   Print("[QBP ", _Symbol, "] ", msg);
}

void Reject(const string why)
{
   if(why == gLastReject) return;            // évite de répéter le même message à chaque bougie
   gLastReject = why;
   if(InpVerboseLog)
      Log("Signal ignoré : " + why);
}

bool IsNetting()
{
   long mode = AccountInfoInteger(ACCOUNT_MARGIN_MODE);
   return (mode == ACCOUNT_MARGIN_MODE_RETAIL_NETTING || mode == ACCOUNT_MARGIN_MODE_EXCHANGE);
}

int VolumeDigits(const double step)
{
   if(step <= 0.0) return 2;
   return (int)MathMax(0, MathCeil(-MathLog10(step) - 1e-9));
}

bool InHourRange(const int h, const int start, const int end)
{
   if(start == end) return false;
   if(start < end)  return (h >= start && h < end);
   return (h >= start || h < end);
}

//--- Heure d'été
datetime MakeDate(const int y, const int m, const int d)
{
   MqlDateTime s;
   ZeroMemory(s);
   s.year = y; s.mon = m; s.day = d;
   return StructToTime(s);
}

int DayOfWeek(const datetime t)
{
   MqlDateTime s;
   TimeToStruct(t, s);
   return s.day_of_week;
}

datetime NthSunday(const int y, const int m, const int n)
{
   datetime t = MakeDate(y, m, 1);
   while(DayOfWeek(t) != 0) t += 86400;
   return t + (n - 1) * 7 * 86400;
}

datetime LastSunday(const int y, const int m)   // pour mars et octobre (31 jours)
{
   datetime t = MakeDate(y, m, 31);
   while(DayOfWeek(t) != 0) t -= 86400;
   return t;
}

bool IsDst(const datetime t)
{
   MqlDateTime s;
   TimeToStruct(t, s);
   if(InpDstMode == DST_US) return (t >= NthSunday(s.year, 3, 2) && t < NthSunday(s.year, 11, 1));
   if(InpDstMode == DST_EU) return (t >= LastSunday(s.year, 3)   && t < LastSunday(s.year, 10));
   return false;
}

int GMTOffsetHours()
{
   if(InpAutoGMTOffset && !MQLInfoInteger(MQL_TESTER))
   {
      long diff = (long)(TimeTradeServer() - TimeGMT());
      return (int)MathRound(diff / 3600.0);
   }
   return InpServerGMTOffset + (IsDst(TimeCurrent()) ? 1 : 0);
}

datetime GmtNow()
{
   return TimeCurrent() - GMTOffsetHours() * 3600;
}

double MoneyPerLot(const int dir, const double price, const double dist)
{
   if(dist <= 0.0) return 0.0;
   double profit = 0.0;
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double closePrice    = (dir > 0) ? price + dist : price - dist;
   if(OrderCalcProfit(type, _Symbol, 1.0, price, closePrice, profit) && profit != 0.0)
      return MathAbs(profit);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0) return 0.0;
   return dist / tickSize * tickValue;
}

//+------------------------------------------------------------------+
//| POSITIONS                                                        |
//+------------------------------------------------------------------+
bool IsOurPosition()
{
   return (PositionGetString(POSITION_SYMBOL) == _Symbol &&
           PositionGetInteger(POSITION_MAGIC) == InpMagic);
}

bool HasOpenPosition()
{
   bool netting = IsNetting();
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic) return true;
      if(netting) return true;
   }
   return false;
}

double FloatingPnl()
{
   double pnl = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !IsOurPosition()) continue;
      pnl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return pnl;
}

void CloseAll(const string reason)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !IsOurPosition()) continue;
      if(trade.PositionClose(ticket))
         Log("Position #" + (string)ticket + " fermée : " + reason);
      else
         Log("Échec fermeture #" + (string)ticket + " retcode=" + (string)trade.ResultRetcode());
   }
}

//+------------------------------------------------------------------+
//| JOURNÉE & RISQUE                                                 |
//+------------------------------------------------------------------+
void CheckNewDay()
{
   datetime d = iTime(_Symbol, PERIOD_D1, 0);
   if(d == 0)
      d = StringToTime(TimeToString(TimeCurrent(), TIME_DATE));
   if(d != gDayStart)
   {
      gDayStart        = d;
      gDayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      gDailyHalted     = false;
      gDailyReason     = "";
      gLastStatsTime   = 0;
      gLastReject      = "";
   }
}

void UpdateTodayStats()
{
   gTodayClosedPnl = 0.0;
   gTradesToday    = 0;
   gLongsToday     = 0;
   gShortsToday    = 0;
   if(!HistorySelect(gDayStart, TimeCurrent() + 60))
      return;

   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0) continue;
      if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;

      gTodayClosedPnl += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP)
                       + HistoryDealGetDouble(t, DEAL_COMMISSION) + HistoryDealGetDouble(t, DEAL_FEE);

      if(HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         gTradesToday++;
         long type = HistoryDealGetInteger(t, DEAL_TYPE);
         if(type == DEAL_TYPE_BUY)  gLongsToday++;
         if(type == DEAL_TYPE_SELL) gShortsToday++;
      }
   }
}

void UpdateRiskState()
{
   double eq   = AccountInfoDouble(ACCOUNT_EQUITY);
   double peak = GlobalVariableGet(gPeakGV);
   if(eq > peak)
   {
      peak = eq;
      GlobalVariableSet(gPeakGV, peak);
   }
   gCurrentDD = (peak > 0.0) ? (peak - eq) / peak * 100.0 : 0.0;

   if(!gGlobalHalted && gCurrentDD >= InpMaxDrawdownPct)
   {
      gGlobalHalted = true;
      gGlobalReason = "Drawdown max atteint (" + DoubleToString(gCurrentDD, 2) + "%)";
      Log("EA DÉSACTIVÉ : " + gGlobalReason);
      CloseAll(gGlobalReason);
      if(!MQLInfoInteger(MQL_TESTER))
         Alert("QuantBreakoutPro ", _Symbol, " : ", gGlobalReason);
   }

   if(TimeCurrent() != gLastStatsTime)
   {
      gLastStatsTime = TimeCurrent();
      UpdateTodayStats();
   }

   if(gDailyHalted) return;
   double dayPnl = gTodayClosedPnl + FloatingPnl();
   if(gDayStartBalance > 0.0 && -dayPnl >= gDayStartBalance * InpMaxDailyLossPct / 100.0)
   {
      gDailyHalted = true;
      gDailyReason = "Perte journalière max (" + DoubleToString(dayPnl, 2) + ")";
      Log("Arrêt pour la journée : " + gDailyReason);
      CloseAll(gDailyReason);
   }
}

//+------------------------------------------------------------------+
//| RANGE ASIATIQUE                                                  |
//+------------------------------------------------------------------+
void DrawRange(const datetime t1, const datetime t2, const double hi, const double lo, const bool valid)
{
   if(!InpDrawRange) return;
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)) return;
   string name = "QBP_" + TimeToString(t1, TIME_DATE);
   ObjectDelete(0, name);
   if(ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, hi, t2, lo))
   {
      ObjectSetInteger(0, name, OBJPROP_COLOR, valid ? clrDodgerBlue : clrDimGray);
      ObjectSetInteger(0, name, OBJPROP_FILL, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   }
}

void UpdateRange()
{
   int      off    = GMTOffsetHours();
   long     gmtNow = (long)(TimeCurrent() - off * 3600);
   datetime gmtDay = (datetime)(gmtNow - gmtNow % 86400);

   if(gmtDay != gRangeDay)
   {
      gRangeDay   = gmtDay;
      gRangeReady = false;
      gRangeValid = false;
      gRangeInfo  = "en construction";
   }
   if(gRangeReady) return;

   datetime rs = gmtDay + InpRangeStartGMT * 3600 + off * 3600;   // heure serveur
   datetime re = gmtDay + InpRangeEndGMT   * 3600 + off * 3600;
   if(TimeCurrent() < re) return;

   MqlRates rates[];
   int n = CopyRates(_Symbol, PERIOD_M5, rs, re - 1, rates);
   if(n < 0) return;                         // données pas prêtes : réessai à la prochaine bougie

   double atrD1;
   if(!GetBuf(hAtrD1, 0, 1, atrD1) || atrD1 <= 0.0) return;

   gRangeReady = true;
   int expected = (InpRangeEndGMT - InpRangeStartGMT) * 12;
   if(n < expected / 2)
   {
      gRangeInfo = "données insuffisantes (" + (string)n + " bougies)";
      return;
   }

   double hi = rates[0].high, lo = rates[0].low;
   for(int i = 1; i < n; i++)
   {
      if(rates[i].high > hi) hi = rates[i].high;
      if(rates[i].low  < lo) lo = rates[i].low;
   }
   gRangeHigh = hi;
   gRangeLow  = lo;

   double widthPips = (hi - lo) / gPip;
   double ratio     = (hi - lo) / atrD1;
   gRangeValid = (widthPips >= InpMinRangePips && widthPips <= InpMaxRangePips &&
                  ratio >= InpRangeAtrMin && ratio <= InpRangeAtrMax);

   gRangeInfo = StringFormat("%s - %s (%.1f pips, %.2f ATR) %s",
                             DoubleToString(lo, _Digits), DoubleToString(hi, _Digits),
                             widthPips, ratio, gRangeValid ? "VALIDE" : "REJETÉ");
   if(InpVerboseLog) Log("Range asiatique : " + gRangeInfo);
   DrawRange(rs, re, hi, lo, gRangeValid);
}

//+------------------------------------------------------------------+
//| FILTRES                                                          |
//+------------------------------------------------------------------+
bool NewsBlocked(string &why)
{
   if(!InpUseNewsFilter || MQLInfoInteger(MQL_TESTER))
      return false;

   if(gNewsCheckTime != 0 && TimeCurrent() - gNewsCheckTime < 60)
   { why = gNewsInfo; return gNewsBlocked; }

   gNewsCheckTime = TimeCurrent();
   gNewsBlocked   = false;
   gNewsInfo      = "";

   datetime now  = TimeTradeServer();
   datetime from = now - InpNewsAfterMin * 60;
   datetime to   = now + InpNewsBeforeMin * 60;

   string ccys[2];
   ccys[0] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_BASE);
   ccys[1] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT);

   for(int c = 0; c < 2 && !gNewsBlocked; c++)
   {
      if(ccys[c] == "") continue;
      MqlCalendarValue values[];
      if(!CalendarValueHistory(values, from, to, NULL, ccys[c]))
         continue;
      for(int i = 0; i < ArraySize(values); i++)
      {
         MqlCalendarEvent ev;
         if(!CalendarEventById(values[i].event_id, ev)) continue;
         if(ev.importance == CALENDAR_IMPORTANCE_HIGH)
         {
            gNewsBlocked = true;
            gNewsInfo    = "news " + ccys[c] + " : " + ev.name + " à " + TimeToString(values[i].time, TIME_MINUTES);
            break;
         }
      }
   }
   why = gNewsInfo;
   return gNewsBlocked;
}

bool SpreadOk(string &why)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) { why = "pas de tick"; return false; }
   double spreadPips = (tick.ask - tick.bid) / gPip;
   if(spreadPips > InpMaxSpreadPips)
   {
      why = "spread " + DoubleToString(spreadPips, 2) + " pips > " + DoubleToString(InpMaxSpreadPips, 2);
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| LOT & ORDRES                                                     |
//+------------------------------------------------------------------+
double CalcLot(const int dir, const double price, const double slDist)
{
   double riskMoney  = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double lossPerLot = MoneyPerLot(dir, price, slDist) + InpCommissionPerLot;
   if(lossPerLot <= 0.0) return 0.0;

   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0.0) step = 0.01;

   double lot = riskMoney / lossPerLot;
   lot = MathFloor(lot / step + 1e-9) * step;
   if(lot < vmin) return 0.0;
   if(lot > vmax) lot = vmax;
   return NormalizeDouble(lot, VolumeDigits(step));
}

bool IsRetryable(const uint rc)
{
   return (rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED ||
           rc == TRADE_RETCODE_PRICE_OFF || rc == TRADE_RETCODE_TIMEOUT ||
           rc == TRADE_RETCODE_CONNECTION || rc == TRADE_RETCODE_TOO_MANY_REQUESTS);
}

void OpenTrade(const int dir)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;

   double price  = (dir > 0) ? tick.ask : tick.bid;
   double spread = tick.ask - tick.bid;
   double mid    = (gRangeHigh + gRangeLow) / 2.0;
   double slLvl  = (InpSLMode == SL_MID) ? mid : ((dir > 0) ? gRangeLow : gRangeHigh);

   double slDist  = (dir > 0) ? price - slLvl : slLvl - price;
   double minDist = MathMax(InpMinSLPips * gPip,
                            (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point + spread + 2 * _Point);
   if(slDist < minDist) slDist = minDist;
   if(slDist > InpMaxSLPips * gPip)
   { Reject("SL de " + DoubleToString(slDist / gPip, 1) + " pips > max " + DoubleToString(InpMaxSLPips, 1)); return; }
   double tpDist = slDist * InpRR;

   double tpMoney   = MoneyPerLot(dir, price, tpDist);
   double costMoney = MoneyPerLot(dir, price, spread) + InpCommissionPerLot;
   if(tpMoney <= 0.0) { Reject("valeur du TP incalculable"); return; }
   double costRatio = costMoney / tpMoney;
   if(costRatio > InpMaxCostRatio)
   { Reject("coûts/TP = " + DoubleToString(costRatio * 100.0, 1) + "% trop élevés"); return; }

   double lot = CalcLot(dir, price, slDist);
   if(lot <= 0.0) { Reject("lot calculé inférieur au lot minimum"); return; }

   double margin = 0.0;
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(OrderCalcMargin(type, _Symbol, lot, price, margin) &&
      margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.9)
   { Reject("marge insuffisante"); return; }

   for(int attempt = 1; attempt <= MathMax(1, InpMaxRetries); attempt++)
   {
      if(!SymbolInfoTick(_Symbol, tick)) return;
      price = (dir > 0) ? tick.ask : tick.bid;
      double sl = NormalizeDouble((dir > 0) ? price - slDist : price + slDist, _Digits);
      double tp = NormalizeDouble((dir > 0) ? price + tpDist : price - tpDist, _Digits);

      bool ok = (dir > 0) ? trade.Buy(lot, _Symbol, price, sl, tp, InpComment)
                          : trade.Sell(lot, _Symbol, price, sl, tp, InpComment);
      uint rc = trade.ResultRetcode();
      if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL || rc == TRADE_RETCODE_PLACED))
      {
         Log(StringFormat("%s %.2f lot @ %s  SL=%s (%.1f pips)  TP=%s  coûts/TP=%.1f%%",
                          (dir > 0 ? "ACHAT" : "VENTE"), lot,
                          DoubleToString(trade.ResultPrice(), _Digits),
                          DoubleToString(sl, _Digits), slDist / gPip,
                          DoubleToString(tp, _Digits), costRatio * 100.0));
         if(dir > 0) gLongsToday++; else gShortsToday++;
         gTradesToday++;
         return;
      }
      Log("Échec ordre (tentative " + (string)attempt + ") retcode=" + (string)rc + " " + trade.ResultRetcodeDescription());
      if(!IsRetryable(rc)) return;
      Sleep(200);
   }
}

//+------------------------------------------------------------------+
//| ENTRÉE                                                           |
//+------------------------------------------------------------------+
bool IsNewBar()
{
   datetime t = iTime(_Symbol, InpSignalTF, 0);
   if(t == 0 || t == gLastBarTime) return false;
   gLastBarTime = t;
   return true;
}

void TryEntry()
{
   if(gGlobalHalted || gDailyHalted || !gRangeValid) return;
   if(HasOpenPosition()) return;
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED) || !TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return;
   if(InpMaxTradesPerDay > 0 && gTradesToday >= InpMaxTradesPerDay) return;

   MqlDateTime g;
   TimeToStruct(GmtNow(), g);
   if(g.day_of_week == 0 || g.day_of_week == 6) return;
   if(!InHourRange(g.hour, InpEntryStartGMT, InpEntryEndGMT)) return;

   double c1    = iClose(_Symbol, InpSignalTF, 1);
   double buf   = InpBufferPips * gPip;
   double width = gRangeHigh - gRangeLow;

   int dir = 0;
   if(c1 > gRangeHigh + buf) dir =  1;
   if(c1 < gRangeLow  - buf) dir = -1;
   if(dir == 0) return;
   if(dir > 0 && gLongsToday  > 0) return;   // une seule cassure par sens et par jour
   if(dir < 0 && gShortsToday > 0) return;

   string side = (dir > 0) ? "achat" : "vente";
   string why  = "";

   double chase = (dir > 0) ? c1 - gRangeHigh : gRangeLow - c1;
   if(chase > InpMaxChaseFrac * width)
   { Reject(side + " : cassure déjà trop loin (" + DoubleToString(chase / gPip, 1) + " pips)"); return; }

   if(InpUseTrendFilter)
   {
      double ema;
      if(!GetBuf(hEma, 0, 1, ema)) return;
      if((dir > 0 && c1 < ema) || (dir < 0 && c1 > ema))
      { Reject(side + " contre l'EMA" + (string)InpTrendEma + " de tendance"); return; }
   }

   if(NewsBlocked(why)) { Reject(side + " : " + why); return; }
   if(!SpreadOk(why))   { Reject(side + " : " + why); return; }

   OpenTrade(dir);
}

//+------------------------------------------------------------------+
//| GESTION DES POSITIONS                                            |
//+------------------------------------------------------------------+
void ManagePositions()
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;

   MqlDateTime g;
   TimeToStruct(GmtNow(), g);
   bool closeTime = InHourRange(g.hour, InpCloseHourGMT, InpEntryStartGMT);

   double stops  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double freeze = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !IsOurPosition()) continue;

      // 1) Fermeture forcée en fin de journée
      if(closeTime)
      {
         if(trade.PositionClose(ticket))
            Log("Fermeture de fin de journée #" + (string)ticket);
         continue;
      }

      bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double cur   = isBuy ? tick.bid : tick.ask;
      if(tp == 0.0 || InpRR <= 0.0) continue;

      double risk = MathAbs(tp - open) / InpRR;   // R initial, déduit du TP (jamais modifié)
      if(risk <= 0.0) continue;
      double profitDist = isBuy ? cur - open : open - cur;
      if(profitDist < InpBETriggerR * risk) continue;

      double newSL = sl;
      if(isBuy)
      {
         if(InpUseBreakEven)
         {
            double be = open + InpBEOffsetPips * gPip;
            if(newSL == 0.0 || newSL < be) newSL = be;
         }
         if(InpUseTrailing)
         {
            double tr = cur - InpTrailR * risk;
            if(newSL == 0.0 || tr > newSL) newSL = tr;
         }
         newSL = NormalizeDouble(newSL, _Digits);
         if(newSL == sl || (sl != 0.0 && newSL <= sl + _Point)) continue;
         if(newSL >= cur - stops) continue;
      }
      else
      {
         if(InpUseBreakEven)
         {
            double be = open - InpBEOffsetPips * gPip;
            if(newSL == 0.0 || newSL > be) newSL = be;
         }
         if(InpUseTrailing)
         {
            double tr = cur + InpTrailR * risk;
            if(newSL == 0.0 || tr < newSL) newSL = tr;
         }
         newSL = NormalizeDouble(newSL, _Digits);
         if(newSL == sl || (sl != 0.0 && newSL >= sl - _Point)) continue;
         if(newSL <= cur + stops) continue;
      }

      if(freeze > 0.0)
      {
         if(sl != 0.0 && MathAbs(cur - sl) <= freeze) continue;
         if(MathAbs(cur - tp) <= freeze) continue;
      }

      if(trade.PositionModify(ticket, newSL, tp))
         Log("SL déplacé #" + (string)ticket + " → " + DoubleToString(newSL, _Digits));
   }
}

//+------------------------------------------------------------------+
//| PANNEAU                                                          |
//+------------------------------------------------------------------+
void DrawPanel()
{
   MqlTick tick;
   SymbolInfoTick(_Symbol, tick);
   string news = "";
   bool newsBlk = NewsBlocked(news);

   string state = "ACTIF";
   if(gGlobalHalted)     state = "DÉSACTIVÉ : " + gGlobalReason;
   else if(gDailyHalted) state = "PAUSE JOUR : " + gDailyReason;

   string txt = "";
   txt += "QuantBreakoutPro  |  " + _Symbol + "  |  Magic " + (string)InpMagic + "\n";
   txt += "État        : " + state + "\n";
   txt += "Heure GMT   : " + TimeToString(GmtNow(), TIME_MINUTES) + "  (décalage serveur " + (string)GMTOffsetHours() + "h)\n";
   txt += "Range       : " + gRangeInfo + "\n";
   txt += "Spread      : " + DoubleToString((tick.ask - tick.bid) / gPip, 2) + " pips\n";
   txt += "News        : " + (InpUseNewsFilter ? (MQLInfoInteger(MQL_TESTER) ? "inactif (testeur)" : (newsBlk ? news : "OK")) : "désactivé") + "\n";
   txt += "PnL du jour : " + DoubleToString(gTodayClosedPnl + FloatingPnl(), 2) + " " + AccountInfoString(ACCOUNT_CURRENCY) + "\n";
   txt += "Trades jour : " + (string)gTradesToday + " / " + (string)InpMaxTradesPerDay + "\n";
   txt += "Drawdown    : " + DoubleToString(gCurrentDD, 2) + "% (max " + DoubleToString(InpMaxDrawdownPct, 1) + "%)\n";
   txt += "Dernier rejet : " + gLastReject;
   Comment(txt);
}

//+------------------------------------------------------------------+
//| ÉVÉNEMENTS                                                       |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpRR <= 0.0 || InpRiskPercent <= 0.0 || InpRiskPercent > 5.0 ||
      InpRangeStartGMT < 0 || InpRangeEndGMT > 23 || InpRangeStartGMT >= InpRangeEndGMT ||
      InpEntryStartGMT < InpRangeEndGMT || InpEntryEndGMT <= InpEntryStartGMT || InpCloseHourGMT <= InpEntryEndGMT)
   {
      Print("QuantBreakoutPro : paramètres invalides (range début < fin ≤ entrée début < entrée fin < fermeture, RR > 0, risque 0-5 %).");
      return INIT_PARAMETERS_INCORRECT;
   }

   gPip = (_Digits == 3 || _Digits == 5) ? 10.0 * _Point : _Point;

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints(InpMaxSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetMarginMode();
   trade.LogLevel(LOG_LEVEL_ERRORS);

   hAtrD1 = iATR(_Symbol, PERIOD_D1, InpAtrD1Period);
   hEma   = iMA(_Symbol, InpTrendTF, InpTrendEma, 0, MODE_EMA, PRICE_CLOSE);
   if(hAtrD1 == INVALID_HANDLE || hEma == INVALID_HANDLE)
   {
      Print("QuantBreakoutPro : impossible de créer les indicateurs, erreur ", GetLastError());
      return INIT_FAILED;
   }

   gPeakGV = "QBP_PEAK_" + _Symbol + "_" + (string)InpMagic;
   if(InpResetPeakEquity || !GlobalVariableCheck(gPeakGV))
      GlobalVariableSet(gPeakGV, AccountInfoDouble(ACCOUNT_EQUITY));

   if(InpUseNewsFilter && MQLInfoInteger(MQL_TESTER))
      Print("QuantBreakoutPro : le calendrier économique n'est pas disponible dans le testeur, filtre news ignoré.");

   CheckNewDay();
   Log("Initialisé. Pip = " + DoubleToString(gPip, _Digits) + ", compte " + (IsNetting() ? "netting" : "hedging") +
       ", décalage GMT actuel = " + (string)GMTOffsetHours() + "h");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(hAtrD1 != INVALID_HANDLE) IndicatorRelease(hAtrD1);
   if(hEma   != INVALID_HANDLE) IndicatorRelease(hEma);
   ObjectsDeleteAll(0, "QBP_");
   Comment("");
}

void OnTick()
{
   CheckNewDay();
   UpdateRiskState();
   ManagePositions();
   if(IsNewBar())
   {
      UpdateRange();
      TryEntry();
   }
   if(InpShowPanel)
      DrawPanel();
}

//+------------------------------------------------------------------+
//| Critère d'optimisation + résumé net de commission                |
//+------------------------------------------------------------------+
double OnTester()
{
   double trades = TesterStatistics(STAT_TRADES);
   double profit = TesterStatistics(STAT_PROFIT);
   double grossP = TesterStatistics(STAT_GROSS_PROFIT);
   double grossL = MathAbs(TesterStatistics(STAT_GROSS_LOSS));
   double dd     = TesterStatistics(STAT_EQUITY_DDREL_PERCENT) / 100.0;
   double wins   = TesterStatistics(STAT_PROFIT_TRADES);

   double totalLots = 0.0, chargedComm = 0.0;
   if(HistorySelect(0, TimeCurrent() + 1))
   {
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
      {
         ulong t = HistoryDealGetTicket(i);
         if(t == 0) continue;
         if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
         if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;
         chargedComm += HistoryDealGetDouble(t, DEAL_COMMISSION) + HistoryDealGetDouble(t, DEAL_FEE);
         long entry = HistoryDealGetInteger(t, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT)
            totalLots += HistoryDealGetDouble(t, DEAL_VOLUME);
      }
   }

   double simComm = 0.0;
   if(InpSimCommissionTest && chargedComm == 0.0)
      simComm = totalLots * InpCommissionPerLot;

   double netProfit = profit - simComm;
   double pf        = (grossL + simComm > 0.0) ? grossP / (grossL + simComm) : 10.0;
   if(pf > 10.0) pf = 10.0;

   Print("===== RÉSUMÉ QuantBreakoutPro =====");
   Print("Trades : ", (int)trades, "  |  Gagnants : ", (trades > 0 ? DoubleToString(wins / trades * 100.0, 1) : "0"), " %");
   Print("Volume total : ", DoubleToString(totalLots, 2), " lots  |  Commission facturée : ", DoubleToString(chargedComm, 2),
         "  |  Commission simulée : ", DoubleToString(simComm, 2));
   Print("Profit brut testeur : ", DoubleToString(profit, 2), "  |  PROFIT NET APRÈS COMMISSION : ", DoubleToString(netProfit, 2));
   Print("Profit Factor après commission : ", DoubleToString(pf, 2), "  |  DD equity : ", DoubleToString(dd * 100.0, 2), " %");

   if(trades < 100 || netProfit <= 0.0) return 0.0;
   return pf * MathSqrt(trades) * (1.0 - dd);
}
//+------------------------------------------------------------------+
