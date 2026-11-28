#property strict
#include <RabbitQuant/OpenFeature.mqh>

input string SdkKey = "";
input long MagicNumber = 1001;
OpenFeatureClient features;

void RefreshFlags()
{
   EvaluationContext context(AccountInfoInteger(ACCOUNT_LOGIN), MagicNumber, _Symbol);
   features.Refresh(context);
}

int OnInit()
{
   if(!features.Init(SdkKey) || !EventSetTimer(30))
      return INIT_FAILED;
   RefreshFlags();
   return INIT_SUCCEEDED;
}

void OnTimer()
{
   RefreshFlags();
}

void OnTick()
{
   EvaluationContext context(AccountInfoInteger(ACCOUNT_LOGIN), MagicNumber, _Symbol);
   if(!features.GetBooleanValue("trading_enabled", false, context))
      return;
   double lots = features.GetDoubleValue("max_lot_size", 0.10, context);
   Comment("Configured lot limit: ", lots);
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   Comment("");
}
