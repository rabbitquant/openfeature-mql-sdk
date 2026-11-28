#include <RabbitQuant/OpenFeature.mqh>

OpenFeatureClient features;
OpenFeatureMemoryProvider flags;

int OnInit()
{
   if(!flags.SetBoolean("trading_enabled", true) || !flags.SetDouble("max_lot_size", 0.20))
      return INIT_FAILED;
   features.SetProvider(GetPointer(flags));
   if(!features.GetBooleanValue("trading_enabled", false) ||
      features.GetDoubleValue("max_lot_size", 0.10) != 0.20)
      return INIT_FAILED;
   Print("OpenFeature offline example passed");
   return INIT_SUCCEEDED;
}

void OnTick()
{
   if(features.GetBooleanValue("trading_enabled", false))
      Comment("Backtest lot limit: ", features.GetDoubleValue("max_lot_size", 0.10));
}

void OnDeinit(const int reason)
{
   Comment("");
}
