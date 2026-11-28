#include <RabbitQuant/OpenFeature.mqh>

input string SmokeUrl = "";

class FixtureTransport : public OpenFeatureOfrepTransport
{
public:
   int calls;
   int status;
   string payload;
   string receivedBody;
   string receivedUrl;
   string receivedHeaders;
   int receivedTimeout;

   FixtureTransport() { calls = 0; status = 200; }

   virtual int Post(const string url, const string headers, const int timeoutMs,
                    const string body, string &response, int &terminalError)
   {
      calls++;
      receivedBody = body;
      receivedUrl = url;
      receivedHeaders = headers;
      receivedTimeout = timeoutMs;
      response = payload;
      terminalError = status < 0 ? 5203 : 0;
      return status;
   }
};

int failures = 0;

void Expect(const bool condition, const string description)
{
   if(condition)
      return;
   failures++;
   Print("FAIL: ", description);
}

void TestLocal()
{
   OpenFeatureMemoryProvider memory;
   OpenFeatureClient client;
   OpenFeatureBooleanDetails booleanDetails;
   client.GetBooleanDetails("local", true, booleanDetails);
   Expect(booleanDetails.value && booleanDetails.reason == "DEFAULT" && booleanDetails.errorCode == "",
          "no-op default");
   client.SetProvider(GetPointer(memory));
   Expect(memory.SetBoolean("local", true), "seed boolean");
   Expect(memory.SetDouble("number", 0.25), "seed number");
   Expect(memory.SetString("label", "offline"), "seed string");
   Expect(memory.SetObject("shape", "{\"x\":[true,null]}"), "seed object");
   Expect(!memory.SetObject("shape", "[1,]"), "reject malformed object");
   Expect(client.GetBooleanValue("local", false), "in-memory boolean");
   Expect(client.GetDoubleValue("number", 0.0) == 0.25, "in-memory number");
   Expect(client.GetStringValue("label", "") == "offline", "in-memory string");
   Expect(client.GetObjectValue("shape", "{}") == "{\"x\":[true,null]}", "in-memory structure");
   client.GetBooleanDetails("missing", true, booleanDetails);
   Expect(booleanDetails.value && booleanDetails.errorCode == "FLAG_NOT_FOUND", "in-memory missing key");
   client.GetBooleanDetails("number", true, booleanDetails);
   Expect(booleanDetails.value && booleanDetails.errorCode == "TYPE_MISMATCH", "in-memory type mismatch");
}

void TestRemote()
{
   FixtureTransport transport;
   OpenFeatureOfrepProvider provider;
   OpenFeatureClient client;
   EvaluationContext context(9007199254740993, -17, "EUR\"\\\n" + ShortToString(0x00E9));
   EvaluationContext other(9007199254740993, -18, "EUR\"\\\n" + ShortToString(0x00E9));
   OpenFeatureBooleanDetails details;
   provider.SetTransport(GetPointer(transport));
   Expect(provider.Configure("unit-test-key", "https://example.invalid/", 700), "configure remote");
   client.SetProvider(GetPointer(provider));

   client.GetBooleanDetails("active", false, context, details);
   Expect(!details.value && details.errorCode == "PROVIDER_NOT_READY" && transport.calls == 0,
          "before refresh is local and uses fallback");

   transport.payload = "{\"flags\":["
                       "{\"key\":\"active\",\"value\":true,\"variant\":\"rule-0\",\"reason\":\"TARGETING_MATCH\",\"metadata\":{\"team\":\"rq\"}},"
                       "{\"key\":\"number\",\"value\":2.5e-1},"
                       "{\"key\":\"label\",\"value\":\"caf\\u00e9 \\uD83D\\uDE00\"},"
                       "{\"key\":\"empty\",\"value\":\"\"},"
                       "{\"key\":\"shape\",\"value\":{\"a\":[1,false,null]}},"
                       "{\"key\":\"list\",\"value\":[{\"nested\":true}]},"
                       "{\"key\":\"disabled\",\"reason\":\"DISABLED\"},"
                       "{\"key\":\"failed\",\"errorCode\":\"GENERAL\",\"errorDetails\":\"fixture error\"}"
                       "]}";
   Expect(client.Refresh(context) && transport.calls == 1, "one bulk request per refresh");
   Expect(transport.receivedUrl == "https://example.invalid/ofrep/v1/evaluate/flags" &&
          transport.receivedTimeout == 700 &&
          StringFind(transport.receivedHeaders, "Authorization: Bearer unit-test-key\r\n") >= 0,
          "OFREP URL, timeout and authorization");
   Expect(transport.receivedBody == "{\"context\":{\"account\":9007199254740993,\"magicNumber\":-17,\"instrument\":\"EUR\\\"\\\\\\u000a" +
          ShortToString(0x00E9) + "\"}}", "signed integer context, Unicode and escaping");

   client.GetBooleanDetails("active", false, context, details);
   Expect(details.value && details.flagKey == "active" && details.reason == "TARGETING_MATCH" &&
          details.variant == "rule-0" && details.errorCode == "" && details.flagMetadata == "{\"team\":\"rq\"}",
          "remote success details");
   Expect(client.GetBooleanValue("active", false), "implicit latest refresh context");
   Expect(client.GetDoubleValue("number", 0.0, context) == 0.25, "remote number exponent");
   ushort surrogate[2];
   surrogate[0] = 0xD83D;
   surrogate[1] = 0xDE00;
   Expect(client.GetStringValue("label", "", context) ==
          "caf" + ShortToString(0x00E9) + " " + ShortArrayToString(surrogate, 0, 2), "decode Unicode escapes");
   Expect(client.GetStringValue("empty", "fallback", context) == "", "empty string flag");
   Expect(client.GetObjectValue("shape", "{}", context) == "{\"a\":[1,false,null]}", "nested object");
   Expect(client.GetObjectValue("list", "{}", context) == "[{\"nested\":true}]", "array flag");

   client.GetBooleanDetails("disabled", true, context, details);
   Expect(details.value && details.reason == "DISABLED" && details.errorCode == "", "disabled fallback");
   client.GetBooleanDetails("failed", false, context, details);
   Expect(!details.value && details.errorCode == "GENERAL" && details.errorMessage == "fixture error",
          "inline OFREP error");
   client.GetBooleanDetails("absent", false, context, details);
   Expect(!details.value && details.errorCode == "FLAG_NOT_FOUND", "missing remote flag");
   client.GetBooleanDetails("number", false, context, details);
   Expect(!details.value && details.errorCode == "TYPE_MISMATCH", "remote type mismatch");
   client.GetBooleanDetails("active", false, other, details);
   Expect(!details.value && details.errorCode == "PROVIDER_NOT_READY" && transport.calls == 1,
          "different context and repeated getters do not fetch");

   transport.payload = "{\"flags\":[{\"key\":\"active\",\"value\":true},{\"key\":\"bad\",\"value\":01}]}";
   Expect(!client.Refresh(context), "malformed snapshot rejected");
   client.GetBooleanDetails("active", false, context, details);
   Expect(!details.value && details.errorCode == "PARSE_ERROR", "malformed refresh discards snapshot");
   transport.status = 401;
   Expect(!client.Refresh(context), "unauthorized refresh");
   client.GetBooleanDetails("active", false, context, details);
   Expect(!details.value && StringFind(details.errorMessage, "401") >= 0, "authorization error details");
   transport.status = -1;
   Expect(!client.Refresh(context), "network failure");
   client.GetBooleanDetails("active", false, context, details);
   Expect(!details.value && StringFind(details.errorMessage, "5203") >= 0, "terminal error details");

   transport.status = 200;
   transport.payload = "{\"flags\":[{\"key\":\"active\",\"value\":true}]}";
   Expect(client.Refresh(other) && client.GetBooleanValue("active", false, other) &&
          !client.GetBooleanValue("active", false, context) && transport.calls == 5, "recovery with new context");
   transport.payload = "{\"flags\":[]}";
   Expect(client.Refresh(other) && !client.GetBooleanValue("active", false, other), "empty snapshot replaces previous");
}

void TestNative()
{
   OpenFeatureClient client;
   EvaluationContext context(9007199254740993, -17, "caf" + ShortToString(0x00E9));
   Expect(client.Init("smoke-test-key", SmokeUrl), "native provider configuration");
   Expect(client.Refresh(context), "native HTTP refresh");
   OpenFeatureStringDetails details;
   client.GetStringDetails("label", "", context, details);
   Expect(details.value == "caf" + ShortToString(0x00E9) && details.reason == "STATIC", "native UTF-8 response");
   if(details.errorCode != "")
      Print("Native diagnostic: ", details.errorCode, " ", details.errorMessage);
}

void OnStart()
{
   TestLocal();
   TestRemote();
   if(SmokeUrl != "")
      TestNative();
   if(failures == 0)
      Print("OpenFeature tests passed");
   else
      Print("OpenFeature tests failed: ", failures);
}
