//+------------------------------------------------------------------+
//|                                              QuantScalperPro.mq5 |
//|   EA de scalping forex : mean-reversion M1 dans la tendance M15  |
//|                                                                  |
//|   AVERTISSEMENT : aucun résultat futur n'est garanti. Testez en  |
//|   "Every tick based on real ticks" puis en démo avant le réel.   |
//+------------------------------------------------------------------+
#property copyright   "QuantScalperPro"
#property version     "1.00"
#property description "Scalping M1 mean-reversion filtré par tendance M15, ATR, spread, sessions et news."
#property description "Risque fixe en % du capital. Pas de martingale, pas de grid."

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| PARAMÈTRES                                                       |
//+------------------------------------------------------------------+
input group "=== Général ==="
input long            InpMagic              = 260512;     // Magic Number
input string          InpComment            = "QSP";      // Commentaire des ordres

input group "=== Filtre de tendance (timeframe supérieur) ==="
input ENUM_TIMEFRAMES InpTrendTF            = PERIOD_M15; // Timeframe de tendance
input int             InpEmaFast            = 50;         // EMA rapide
input int             InpEmaSlow            = 200;        // EMA lente
input int             InpSlopeBars          = 5;          // Barres pour mesurer la pente de l'EMA rapide
input double          InpMinSlopePips       = 0.5;        // Pente minimale de l'EMA rapide (pips)

input group "=== Signal (timeframe d'exécution) ==="
input ENUM_TIMEFRAMES InpSignalTF           = PERIOD_M1;  // Timeframe du signal
input int             InpBBPeriod           = 20;         // Période Bollinger
input double          InpBBDeviation        = 2.0;        // Écart-type Bollinger
input int             InpRsiPeriod          = 7;          // Période RSI
input double          InpRsiBuyLevel        = 25.0;       // RSI max pour un achat (survente)
input double          InpRsiSellLevel       = 75.0;       // RSI min pour une vente (surachat)
input bool            InpRequireConfirm     = true;       // Exiger une bougie de confirmation

input group "=== Filtre de volatilité ==="
input int             InpAtrPeriod          = 14;         // Période ATR
input int             InpAtrLongPeriod      = 100;        // Période ATR long terme (ratio)
input double          InpAtrMinPips         = 0.8;        // ATR minimum (pips)
input double          InpAtrMaxPips         = 6.0;        // ATR maximum (pips)
input double          InpAtrRatioMin        = 0.8;        // Ratio ATR/ATR long minimum
input double          InpAtrRatioMax        = 2.0;        // Ratio ATR/ATR long maximum

input group "=== Sorties ==="
input double          InpSLMult             = 1.5;        // Stop Loss = ATR x
input double          InpTPMult             = 1.2;        // Take Profit = ATR x
input bool            InpUseBreakEven       = true;       // Activer le break-even
input double          InpBETrigger          = 0.6;        // Déclenchement BE / trailing = ATR x
input double          InpBEOffsetPips       = 0.1;        // Marge du BE au-dessus de l'entrée (pips, +1 point ajouté)
input bool            InpUseTrailing        = false;      // Activer le trailing stop ATR
input double          InpTrailMult          = 1.0;        // Distance du trailing = ATR x
input double          InpTrailStepPips      = 0.2;        // Pas minimal de déplacement du trailing (pips)
input int             InpMaxBarsInTrade     = 20;         // Sortie temporelle après N barres (0 = off)
input bool            InpExitAtMiddleBand   = false;      // Sortir en gain au retour à la bande médiane

input group "=== Exécution & coûts ==="
input double          InpMaxSpreadPips      = 1.2;        // Spread maximum (pips)
input double          InpCommissionPerLot   = 7.0;        // Commission aller-retour par lot (devise du compte)
input double          InpMaxCostRatio       = 0.25;       // Coûts (spread + commission) / TP maximum
input int             InpMaxSlippagePoints  = 5;          // Slippage maximum (points)
input int             InpMaxRetries         = 3;          // Tentatives en cas de requote
input bool            InpSimCommissionTest  = true;       // Testeur : déduire la commission si le serveur n'en facture pas

input group "=== Sessions (heures GMT) ==="
input bool            InpAutoGMTOffset      = true;       // Détecter le décalage GMT du serveur (hors testeur)
input int             InpServerGMTOffset    = 2;          // Décalage GMT du serveur (testeur / manuel)
input int             InpSessionStartGMT    = 12;         // Début de session (GMT)
input int             InpSessionEndGMT      = 16;         // Fin de session (GMT, exclue)
input bool            InpBlockRollover      = true;       // Bloquer la période de rollover
input int             InpRolloverStartGMT   = 22;         // Début du rollover (GMT)
input int             InpRolloverEndGMT     = 1;          // Fin du rollover (GMT, exclue)
input int             InpFridayCutoffGMT    = 18;         // Plus d'entrée le vendredi après (GMT)

input group "=== Filtre news (calendrier MQL5) ==="
input bool            InpUseNewsFilter      = true;       // Activer le filtre news (inactif dans le testeur)
input int             InpNewsBeforeMin      = 30;         // Minutes bloquées avant une news forte
input int             InpNewsAfterMin       = 30;         // Minutes bloquées après une news forte

input group "=== Gestion du risque ==="
input double          InpRiskPercent        = 0.5;        // Risque par trade (% du solde)
input double          InpMaxDailyLossPct    = 2.0;        // Perte journalière max (% du solde de début de journée)
input int             InpMaxConsecLosses    = 3;          // Pertes consécutives max par jour
input int             InpMaxTradesPerDay    = 20;         // Trades max par jour
input double          InpMaxDrawdownPct     = 10.0;       // Drawdown max depuis le plus haut d'equity (désactive l'EA)
input bool            InpResetPeakEquity    = false;      // Réinitialiser le plus haut d'equity au démarrage

input group "=== Affichage ==="
input bool            InpShowPanel          = true;       // Afficher le panneau d'information
input bool            InpVerboseLog         = true;       // Journaliser les signaux rejetés

//+------------------------------------------------------------------+
//| VARIABLES GLOBALES                                               |
//+------------------------------------------------------------------+
CTrade   trade;

int      hEmaFast  = INVALID_HANDLE;
int      hEmaSlow  = INVALID_HANDLE;
int      hAtr      = INVALID_HANDLE;
int      hAtrLong  = INVALID_HANDLE;
int      hBB       = INVALID_HANDLE;
int      hRsi      = INVALID_HANDLE;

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
int      gConsecLosses     = 0;
double   gCurrentDD        = 0.0;
datetime gLastStatsTime    = 0;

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
   Print("[QSP ", _Symbol, "] ", msg);
}

void Reject(const string why)
{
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
   return (h >= start || h < end);           // plage qui passe minuit
}

int GMTOffsetHours()
{
   if(InpAutoGMTOffset && !MQLInfoInteger(MQL_TESTER))
   {
      long diff = (long)(TimeTradeServer() - TimeGMT());
      return (int)MathRound(diff / 3600.0);
   }
   return InpServerGMTOffset;
}

// Valeur monétaire (devise du compte) d'un mouvement de "dist" pour 1 lot
double MoneyPerLot(const int dir, const double price, const double dist)
{
   if(dist <= 0.0) return 0.0;
   double profit = 0.0;
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double closePrice    = (dir > 0) ? price + dist : price - dist;
   if(OrderCalcProfit(type, _Symbol, 1.0, price, closePrice, profit) && profit != 0.0)
      return MathAbs(profit);

   // Repli : tick value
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
      if(netting) return true;   // en netting, une autre position sur le symbole bloque l'EA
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
      Log("Nouvelle journée. Solde de référence : " + DoubleToString(gDayStartBalance, 2));
   }
}

void UpdateTodayStats()
{
   gTodayClosedPnl = 0.0;
   gTradesToday    = 0;
   gConsecLosses   = 0;
   if(!HistorySelect(gDayStart, TimeCurrent() + 60))
      return;

   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0) continue;
      if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;

      long   entry = HistoryDealGetInteger(t, DEAL_ENTRY);
      double pnl   = HistoryDealGetDouble(t, DEAL_PROFIT)
                   + HistoryDealGetDouble(t, DEAL_SWAP)
                   + HistoryDealGetDouble(t, DEAL_COMMISSION)
                   + HistoryDealGetDouble(t, DEAL_FEE);
      gTodayClosedPnl += pnl;

      if(entry == DEAL_ENTRY_IN)
         gTradesToday++;
      if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT)
      {
         if(pnl < 0.0) gConsecLosses++;
         else          gConsecLosses = 0;
      }
   }
}

void UpdateRiskState()
{
   // Drawdown global depuis le plus haut d'equity (persistant via variable globale terminal)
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
         Alert("QuantScalperPro ", _Symbol, " : ", gGlobalReason);
   }

   // Statistiques du jour (recalcul au plus une fois par seconde)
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
   else if(InpMaxConsecLosses > 0 && gConsecLosses >= InpMaxConsecLosses)
   {
      gDailyHalted = true;
      gDailyReason = (string)gConsecLosses + " pertes consécutives";
      Log("Arrêt pour la journée : " + gDailyReason);
   }
}

//+------------------------------------------------------------------+
//| FILTRES                                                          |
//+------------------------------------------------------------------+
bool SessionOk(string &why)
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent() - GMTOffsetHours() * 3600, dt);   // heure GMT
   int h = dt.hour;

   if(dt.day_of_week == 0 || dt.day_of_week == 6)
   { why = "week-end"; return false; }
   if(dt.day_of_week == 5 && h >= InpFridayCutoffGMT)
   { why = "vendredi après " + (string)InpFridayCutoffGMT + "h GMT"; return false; }
   if(InpBlockRollover && InHourRange(h, InpRolloverStartGMT, InpRolloverEndGMT))
   { why = "période de rollover"; return false; }
   if(!InHourRange(h, InpSessionStartGMT, InpSessionEndGMT))
   { why = "hors session (" + (string)h + "h GMT)"; return false; }
   return true;
}

bool NewsBlocked(string &why)
{
   if(!InpUseNewsFilter || MQLInfoInteger(MQL_TESTER))
      return false;                         // le calendrier n'est pas disponible dans le testeur

   if(gNewsCheckTime != 0 && TimeCurrent() - gNewsCheckTime < 60)
   { why = gNewsInfo; return gNewsBlocked; }

   gNewsCheckTime = TimeCurrent();
   gNewsBlocked   = false;
   gNewsInfo      = "";

   datetime now  = TimeTradeServer();        // le calendrier est en heure serveur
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
//| CALCUL DU LOT                                                    |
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
   if(lot < vmin) return 0.0;               // le lot minimum dépasserait le risque autorisé
   if(lot > vmax) lot = vmax;
   return NormalizeDouble(lot, VolumeDigits(step));
}

//+------------------------------------------------------------------+
//| OUVERTURE                                                        |
//+------------------------------------------------------------------+
bool IsRetryable(const uint rc)
{
   return (rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED ||
           rc == TRADE_RETCODE_PRICE_OFF || rc == TRADE_RETCODE_TIMEOUT ||
           rc == TRADE_RETCODE_CONNECTION || rc == TRADE_RETCODE_TOO_MANY_REQUESTS);
}

void OpenTrade(const int dir, const double atr)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;

   double price   = (dir > 0) ? tick.ask : tick.bid;
   double spread  = tick.ask - tick.bid;
   double slDist  = atr * InpSLMult;
   double tpDist  = atr * InpTPMult;
   double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point + spread + 2 * _Point;
   if(slDist < minDist) slDist = minDist;
   if(tpDist < minDist) tpDist = minDist;

   // Contrôle des coûts : (spread + commission) / TP
   double tpMoney   = MoneyPerLot(dir, price, tpDist);
   double costMoney = MoneyPerLot(dir, price, spread) + InpCommissionPerLot;
   if(tpMoney <= 0.0) { Reject("valeur du TP incalculable"); return; }
   double costRatio = costMoney / tpMoney;
   if(costRatio > InpMaxCostRatio)
   {
      Reject("coûts/TP = " + DoubleToString(costRatio * 100.0, 1) + "% > " + DoubleToString(InpMaxCostRatio * 100.0, 1) + "%");
      return;
   }

   double lot = CalcLot(dir, price, slDist);
   if(lot <= 0.0) { Reject("lot calculé inférieur au lot minimum (risque trop faible ou SL trop large)"); return; }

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
         Log(StringFormat("%s %.2f lot @ %s  SL=%s  TP=%s  ATR=%.1f pips  coûts/TP=%.1f%%",
                          (dir > 0 ? "ACHAT" : "VENTE"), lot,
                          DoubleToString(trade.ResultPrice(), _Digits),
                          DoubleToString(sl, _Digits), DoubleToString(tp, _Digits),
                          atr / gPip, costRatio * 100.0));
         return;
      }
      Log("Échec ordre (tentative " + (string)attempt + ") retcode=" + (string)rc + " " + trade.ResultRetcodeDescription());
      if(!IsRetryable(rc)) return;
      Sleep(200);
   }
}

//+------------------------------------------------------------------+
//| LOGIQUE D'ENTRÉE                                                 |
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
   if(gGlobalHalted || gDailyHalted) return;
   if(HasOpenPosition()) return;
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED) || !TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return;
   if(InpMaxTradesPerDay > 0 && gTradesToday >= InpMaxTradesPerDay) { Reject("nombre max de trades du jour atteint"); return; }

   // --- Tendance (timeframe supérieur, barres clôturées)
   double emaF1, emaS1, emaFn;
   if(!GetBuf(hEmaFast, 0, 1, emaF1) || !GetBuf(hEmaSlow, 0, 1, emaS1) ||
      !GetBuf(hEmaFast, 0, 1 + InpSlopeBars, emaFn))
      return;                                // données pas encore prêtes
   double slopePips = (emaF1 - emaFn) / gPip;
   int trend = 0;
   if(emaF1 > emaS1 && slopePips >=  InpMinSlopePips) trend =  1;
   if(emaF1 < emaS1 && slopePips <= -InpMinSlopePips) trend = -1;

   // --- Signal (timeframe d'exécution, barres clôturées → pas de repaint)
   int sb = InpRequireConfirm ? 2 : 1;       // barre du setup
   double lower, upper, rsi, atr, atrLong;
   if(!GetBuf(hBB, 2, sb, lower) || !GetBuf(hBB, 1, sb, upper) || !GetBuf(hRsi, 0, sb, rsi) ||
      !GetBuf(hAtr, 0, 1, atr) || !GetBuf(hAtrLong, 0, 1, atrLong))
      return;

   double lowSb  = iLow(_Symbol,  InpSignalTF, sb);
   double highSb = iHigh(_Symbol, InpSignalTF, sb);
   double o1     = iOpen(_Symbol, InpSignalTF, 1);
   double c1     = iClose(_Symbol, InpSignalTF, 1);

   int signal = 0;
   if(lowSb <= lower && rsi < InpRsiBuyLevel && (!InpRequireConfirm || c1 > o1))  signal =  1;
   if(highSb >= upper && rsi > InpRsiSellLevel && (!InpRequireConfirm || c1 < o1)) signal = -1;
   if(signal == 0) return;                   // pas de setup : rien à journaliser

   string side = (signal > 0) ? "achat" : "vente";
   string why  = "";

   if(trend != signal)
   { Reject(side + " contre la tendance M15 (pente " + DoubleToString(slopePips, 2) + " pips)"); return; }

   double atrPips = atr / gPip;
   double ratio   = (atrLong > 0.0) ? atr / atrLong : 0.0;
   if(atrPips < InpAtrMinPips || atrPips > InpAtrMaxPips)
   { Reject(side + " : ATR " + DoubleToString(atrPips, 2) + " pips hors plage"); return; }
   if(ratio < InpAtrRatioMin || ratio > InpAtrRatioMax)
   { Reject(side + " : ratio ATR " + DoubleToString(ratio, 2) + " hors plage"); return; }

   if(!SessionOk(why))   { Reject(side + " : " + why); return; }
   if(NewsBlocked(why))  { Reject(side + " : " + why); return; }
   if(!SpreadOk(why))    { Reject(side + " : " + why); return; }

   OpenTrade(signal, atr);
}

//+------------------------------------------------------------------+
//| GESTION DES POSITIONS OUVERTES                                   |
//+------------------------------------------------------------------+
void ManagePositions()
{
   double atr;
   if(!GetBuf(hAtr, 0, 1, atr) || atr <= 0.0) return;
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;

   double mid = 0.0;
   bool   haveMid = GetBuf(hBB, 0, 0, mid);
   double stops   = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double freeze  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !IsOurPosition()) continue;

      long     ptype = PositionGetInteger(POSITION_TYPE);
      double   open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double   sl    = PositionGetDouble(POSITION_SL);
      double   tp    = PositionGetDouble(POSITION_TP);
      datetime otime = (datetime)PositionGetInteger(POSITION_TIME);
      bool     isBuy = (ptype == POSITION_TYPE_BUY);
      double   cur   = isBuy ? tick.bid : tick.ask;     // prix de clôture

      // 1) Sortie temporelle
      if(InpMaxBarsInTrade > 0)
      {
         int bars = iBarShift(_Symbol, InpSignalTF, otime, false);
         if(bars >= InpMaxBarsInTrade)
         {
            if(trade.PositionClose(ticket))
               Log("Sortie temporelle #" + (string)ticket + " après " + (string)bars + " barres");
            continue;
         }
      }

      // 2) Sortie au retour à la bande médiane (en gain uniquement)
      if(InpExitAtMiddleBand && haveMid)
      {
         bool hit = isBuy ? (cur >= mid && cur > open) : (cur <= mid && cur < open);
         if(hit)
         {
            if(trade.PositionClose(ticket))
               Log("Sortie bande médiane #" + (string)ticket);
            continue;
         }
      }

      // 3) Break-even et trailing
      double profitDist = isBuy ? cur - open : open - cur;
      if(profitDist < InpBETrigger * atr) continue;

      double newSL = sl;
      if(isBuy)
      {
         if(InpUseBreakEven)
         {
            double be = open + InpBEOffsetPips * gPip + _Point;
            if(newSL == 0.0 || newSL < be) newSL = be;
         }
         if(InpUseTrailing)
         {
            double tr = cur - InpTrailMult * atr;
            if(newSL == 0.0 || tr > newSL + InpTrailStepPips * gPip) newSL = tr;
         }
         newSL = NormalizeDouble(newSL, _Digits);
         if(newSL == sl || (sl != 0.0 && newSL <= sl)) continue;
         if(newSL >= cur - stops) continue;
      }
      else
      {
         if(InpUseBreakEven)
         {
            double be = open - InpBEOffsetPips * gPip - _Point;
            if(newSL == 0.0 || newSL > be) newSL = be;
         }
         if(InpUseTrailing)
         {
            double tr = cur + InpTrailMult * atr;
            if(newSL == 0.0 || tr < newSL - InpTrailStepPips * gPip) newSL = tr;
         }
         newSL = NormalizeDouble(newSL, _Digits);
         if(newSL == sl || (sl != 0.0 && newSL >= sl)) continue;
         if(newSL <= cur + stops) continue;
      }

      // Freeze level : modification interdite si le prix est trop proche du SL/TP actuel
      if(freeze > 0.0)
      {
         if(sl != 0.0 && MathAbs(cur - sl) <= freeze) continue;
         if(tp != 0.0 && MathAbs(cur - tp) <= freeze) continue;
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
   string sess = "", news = "";
   bool sessOk  = SessionOk(sess);
   bool newsBlk = NewsBlocked(news);

   string state = "ACTIF";
   if(gGlobalHalted)     state = "DÉSACTIVÉ : " + gGlobalReason;
   else if(gDailyHalted) state = "PAUSE JOUR : " + gDailyReason;

   string txt = "";
   txt += "QuantScalperPro  |  " + _Symbol + "  |  Magic " + (string)InpMagic + "\n";
   txt += "État        : " + state + "\n";
   txt += "Spread      : " + DoubleToString((tick.ask - tick.bid) / gPip, 2) + " pips (max " + DoubleToString(InpMaxSpreadPips, 2) + ")\n";
   txt += "Session     : " + (sessOk ? "OK" : sess) + "\n";
   txt += "News        : " + (InpUseNewsFilter ? (MQLInfoInteger(MQL_TESTER) ? "inactif (testeur)" : (newsBlk ? news : "OK")) : "désactivé") + "\n";
   txt += "PnL du jour : " + DoubleToString(gTodayClosedPnl + FloatingPnl(), 2) + " " + AccountInfoString(ACCOUNT_CURRENCY) + "\n";
   txt += "Trades jour : " + (string)gTradesToday + " / " + (string)InpMaxTradesPerDay + "   Pertes consécutives : " + (string)gConsecLosses + "\n";
   txt += "Drawdown    : " + DoubleToString(gCurrentDD, 2) + "% (max " + DoubleToString(InpMaxDrawdownPct, 1) + "%)\n";
   txt += "Dernier rejet : " + gLastReject;
   Comment(txt);
}

//+------------------------------------------------------------------+
//| ÉVÉNEMENTS                                                       |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpSLMult <= 0.0 || InpTPMult <= 0.0 || InpRiskPercent <= 0.0 || InpRiskPercent > 5.0 ||
      InpSessionStartGMT < 0 || InpSessionStartGMT > 23 || InpSessionEndGMT < 0 || InpSessionEndGMT > 23 ||
      InpSlopeBars < 1 || InpAtrPeriod < 1 || InpAtrLongPeriod < 1)
   {
      Print("QuantScalperPro : paramètres invalides (SL/TP > 0, risque entre 0 et 5 %, heures 0-23).");
      return INIT_PARAMETERS_INCORRECT;
   }

   gPip = (_Digits == 3 || _Digits == 5) ? 10.0 * _Point : _Point;

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints(InpMaxSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetMarginMode();
   trade.LogLevel(LOG_LEVEL_ERRORS);

   hEmaFast = iMA(_Symbol, InpTrendTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   hEmaSlow = iMA(_Symbol, InpTrendTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   hAtr     = iATR(_Symbol, InpSignalTF, InpAtrPeriod);
   hAtrLong = iATR(_Symbol, InpSignalTF, InpAtrLongPeriod);
   hBB      = iBands(_Symbol, InpSignalTF, InpBBPeriod, 0, InpBBDeviation, PRICE_CLOSE);
   hRsi     = iRSI(_Symbol, InpSignalTF, InpRsiPeriod, PRICE_CLOSE);

   if(hEmaFast == INVALID_HANDLE || hEmaSlow == INVALID_HANDLE || hAtr == INVALID_HANDLE ||
      hAtrLong == INVALID_HANDLE || hBB == INVALID_HANDLE || hRsi == INVALID_HANDLE)
   {
      Print("QuantScalperPro : impossible de créer les indicateurs, erreur ", GetLastError());
      return INIT_FAILED;
   }

   gPeakGV = "QSP_PEAK_" + _Symbol + "_" + (string)InpMagic;
   if(InpResetPeakEquity || !GlobalVariableCheck(gPeakGV))
      GlobalVariableSet(gPeakGV, AccountInfoDouble(ACCOUNT_EQUITY));

   if(InpUseNewsFilter && MQLInfoInteger(MQL_TESTER))
      Print("QuantScalperPro : le calendrier économique n'est pas disponible dans le testeur, filtre news ignoré.");

   CheckNewDay();
   Log("Initialisé. Pip = " + DoubleToString(gPip, _Digits) + ", compte " + (IsNetting() ? "netting" : "hedging") +
       ", décalage GMT = " + (string)GMTOffsetHours() + "h");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(hEmaFast != INVALID_HANDLE) IndicatorRelease(hEmaFast);
   if(hEmaSlow != INVALID_HANDLE) IndicatorRelease(hEmaSlow);
   if(hAtr     != INVALID_HANDLE) IndicatorRelease(hAtr);
   if(hAtrLong != INVALID_HANDLE) IndicatorRelease(hAtrLong);
   if(hBB      != INVALID_HANDLE) IndicatorRelease(hBB);
   if(hRsi     != INVALID_HANDLE) IndicatorRelease(hRsi);
   Comment("");
}

void OnTick()
{
   CheckNewDay();
   UpdateRiskState();
   ManagePositions();
   if(IsNewBar())
      TryEntry();
   if(InpShowPanel)
      DrawPanel();
}

//+------------------------------------------------------------------+
//| Critère d'optimisation personnalisé                              |
//| ProfitFactor x sqrt(trades) x (1 - DD relatif)                   |
//+------------------------------------------------------------------+
double OnTester()
{
   double trades = TesterStatistics(STAT_TRADES);
   double profit = TesterStatistics(STAT_PROFIT);
   double grossP = TesterStatistics(STAT_GROSS_PROFIT);
   double grossL = MathAbs(TesterStatistics(STAT_GROSS_LOSS));
   double dd     = TesterStatistics(STAT_EQUITY_DDREL_PERCENT) / 100.0;
   double wins   = TesterStatistics(STAT_PROFIT_TRADES);

   // Volume total et commission réellement facturée par le serveur de test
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

   // Si le serveur ne facture rien (ex. MetaQuotes-Demo), on simule la commission réelle
   double simComm = 0.0;
   if(InpSimCommissionTest && chargedComm == 0.0)
      simComm = totalLots * InpCommissionPerLot;

   double netProfit = profit - simComm;
   double pf        = (grossL + simComm > 0.0) ? grossP / (grossL + simComm) : 10.0;
   if(pf > 10.0) pf = 10.0;                  // PF infini quand aucune perte

   Print("===== RÉSUMÉ QuantScalperPro =====");
   Print("Trades : ", (int)trades, "  |  Gagnants : ", (trades > 0 ? DoubleToString(wins / trades * 100.0, 1) : "0"), " %");
   Print("Volume total : ", DoubleToString(totalLots, 2), " lots  |  Commission facturée : ", DoubleToString(chargedComm, 2),
         "  |  Commission simulée : ", DoubleToString(simComm, 2));
   Print("Profit brut testeur : ", DoubleToString(profit, 2), "  |  PROFIT NET APRÈS COMMISSION : ", DoubleToString(netProfit, 2));
   Print("Profit Factor après commission : ", DoubleToString(pf, 2), "  |  DD equity : ", DoubleToString(dd * 100.0, 2), " %");

   if(trades < 100 || netProfit <= 0.0) return 0.0;
   return pf * MathSqrt(trades) * (1.0 - dd);
}
//+------------------------------------------------------------------+
