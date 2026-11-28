# RabbitQuant OpenFeature SDK

Evaluate feature flags and remote configuration from native MQL4 and MQL5 Expert Advisors. The SDK is header-only and uses the terminal's WebRequest function for OpenFeature Remote Evaluation Protocol (OFREP) requests.

## Install and run

1. In MetaTrader, choose **File → Open Data Folder**. Copy the [RabbitQuant](Include/RabbitQuant/) folder into `MQL4/Include` or `MQL5/Include`.
2. Under **Tools → Options → Expert Advisors**, allow WebRequest for `https://rabbitquant.io`.
3. Copy the [MT4 quickstart](examples/RabbitQuantQuickstart.mq4) or [MT5 quickstart](examples/RabbitQuantQuickstart.mq5) into the terminal's `Experts` folder, compile it, and set its `SdkKey` input to your RabbitQuant SDK key.

```cpp
#include <RabbitQuant/OpenFeature.mqh>

OpenFeatureClient features;

// In OnInit, call features.Init(sdkKey) and EventSetTimer(30).
// In OnInit and OnTimer, build the current context and call features.Refresh(context).
// In OnTick, read flags from the snapshot using the same context.
```

`Init(key, baseUrl, timeoutMs)` configures OFREP without connecting. The defaults are `https://rabbitquant.io` and 1,000 ms. The endpoint uses HTTPS, with HTTP available at `127.0.0.1` for testing. Explicitly allow the selected base URL in the terminal. `EvaluationContext(account, magicNumber, instrument)` sends the numeric `account` and `magicNumber` and the string `instrument`. A default-constructed context sends an empty object.

`Refresh(context)` performs one synchronous bulk request and returns whether it installed a valid snapshot. The quickstarts refresh at startup and every 30 seconds, stopping the timer in `OnDeinit`. The EA can wait up to the configured request timeout during a refresh. Getters read local state. They use the caller's fallback before a successful refresh, after a failed refresh, or for a context that differs from the refreshed context. A failed refresh discards the previous snapshot. A disabled flag without a value uses the caller's fallback and reports reason `DISABLED`.

## Evaluate flags

Use `GetBooleanValue`, `GetDoubleValue`, `GetStringValue`, or `GetObjectValue` with a key, a typed fallback, and an optional context. Omitting the context uses the most recently refreshed context or an empty context. Structured values are returned as JSON object or array strings. The SDK distinguishes numbers, strings, booleans, and structured values.

For diagnostics, use the corresponding details method. For example:

```cpp
OpenFeatureBooleanDetails details;
features.GetBooleanDetails("trading_enabled", false, context, details);
Print(details.flagKey, ": ", details.value, " (", details.reason, ")");
```

Details include `value`, `flagKey`, `reason`, `variant`, `errorCode`, `errorMessage`, and `flagMetadata`. Metadata is a JSON object string and defaults to `{}`. Empty error strings indicate success, including disabled flags that use the fallback.

For deterministic backtests, use the [offline example](examples/OfflineExample.mqh). MetaTrader's Strategy Tester and custom indicators cannot call WebRequest. Create an `OpenFeatureMemoryProvider`, seed it with `SetBoolean`, `SetDouble`, `SetString`, and `SetObject`, and attach it using `client.SetProvider(GetPointer(provider))`. Keep the provider alive while the client uses it. Custom providers can derive from `OpenFeatureProvider` and implement `Resolve` using local state. A client with no configured provider returns the supplied defaults.

This first release supports typed evaluation, evaluation details, provider substitution, and bulk OFREP. Full OpenFeature conformance, including hooks, events, tracking, and domain bindings, is outside its scope.

## Verify and package

Copy the appropriate `tests/OpenFeatureTests.mq4` or `.mq5` and the shared `.mqh` into the terminal's `Scripts` folder. Compile and run the script and look for `OpenFeature tests passed` in the Experts log. Run `OfflineExample` in Strategy Tester and look for `OpenFeature offline example passed`.

To include the native transport check, run `python3 tests/ofrep_fixture.py`, allow `http://127.0.0.1:8765` in MetaTrader, and run the test script with `SmokeUrl` set to that URL. The fixture checks the bearer header and request body before returning an accented UTF-8 value. If the terminal rejects a nonstandard port, run the fixture with `--port 80` in an environment where that port is available. Use `http://127.0.0.1` for both the allowlist and `SmokeUrl`.

Create a source archive from the repository root:

```sh
mkdir -p dist
tar -czf dist/openfeature-mql-sdk.tar.gz LICENSE README.md Include examples tests
```
