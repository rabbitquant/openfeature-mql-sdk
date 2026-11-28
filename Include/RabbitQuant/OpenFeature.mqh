#ifndef RABBITQUANT_OPENFEATURE_MQH
#define RABBITQUANT_OPENFEATURE_MQH

#include "OpenFeatureJson.mqh"

class EvaluationContext
{
private:
   string m_json;

public:
   EvaluationContext() { m_json = "{}"; }
   EvaluationContext(const long account, const long magicNumber, const string instrument)
   {
      m_json = "{\"account\":" + IntegerToString(account) +
               ",\"magicNumber\":" + IntegerToString(magicNumber) +
               ",\"instrument\":" + OpenFeatureJsonQuote(instrument) + "}";
   }

   string ToJson() const { return m_json; }

   void CopyFrom(const EvaluationContext &context) { m_json = context.ToJson(); }
};

struct OpenFeatureDetails
{
   string flagKey;
   string reason;
   string variant;
   string errorCode;
   string errorMessage;
   string flagMetadata;
};

struct OpenFeatureBooleanDetails : OpenFeatureDetails
{
   bool value;
};

struct OpenFeatureDoubleDetails : OpenFeatureDetails
{
   double value;
};

struct OpenFeatureStringDetails : OpenFeatureDetails
{
   string value;
};

struct OpenFeatureObjectDetails : OpenFeatureDetails
{
   string value;
};

struct OpenFeatureFlag
{
   OpenFeatureDetails details;
   OpenFeatureJsonType type;
   bool booleanValue;
   double numberValue;
   string textValue;

   void Clear(const string key)
   {
      details.flagKey = key;
      details.reason = "";
      details.variant = "";
      details.errorCode = "";
      details.errorMessage = "";
      details.flagMetadata = "{}";
      type = OF_JSON_INVALID;
      booleanValue = false;
      numberValue = 0.0;
      textValue = "";
   }

   void Fail(const string code, const string message = "")
   {
      type = OF_JSON_INVALID;
      details.reason = "ERROR";
      details.variant = "";
      details.errorCode = code;
      details.errorMessage = message;
   }
};

class OpenFeatureProvider
{
public:
   virtual bool Refresh(const EvaluationContext &context) { return true; }
   virtual void Resolve(const string key, const EvaluationContext &context, OpenFeatureFlag &flag) = 0;
};

class OpenFeatureMemoryProvider : public OpenFeatureProvider
{
private:
   OpenFeatureFlag m_flags[];

   int Find(const string key) const
   {
      for(int i = 0; i < ArraySize(m_flags); i++)
         if(m_flags[i].details.flagKey == key)
            return i;
      return -1;
   }

   bool Put(const OpenFeatureFlag &flag)
   {
      int index = Find(flag.details.flagKey);
      if(index < 0)
      {
         index = ArraySize(m_flags);
         if(ArrayResize(m_flags, index + 1, 16) != index + 1)
            return false;
      }
      m_flags[index] = flag;
      return true;
   }

public:
   bool SetBoolean(const string key, const bool value)
   {
      OpenFeatureFlag flag;
      flag.Clear(key);
      flag.type = OF_JSON_BOOLEAN;
      flag.booleanValue = value;
      return Put(flag);
   }

   bool SetDouble(const string key, const double value)
   {
      if(!MathIsValidNumber(value))
         return false;
      OpenFeatureFlag flag;
      flag.Clear(key);
      flag.type = OF_JSON_NUMBER;
      flag.numberValue = value;
      return Put(flag);
   }

   bool SetString(const string key, const string value)
   {
      OpenFeatureFlag flag;
      flag.Clear(key);
      flag.type = OF_JSON_STRING;
      flag.textValue = value;
      return Put(flag);
   }

   bool SetObject(const string key, const string json)
   {
      OpenFeatureJson parser;
      if(!parser.Parse(json) || (parser.Type(0) != OF_JSON_OBJECT && parser.Type(0) != OF_JSON_ARRAY))
         return false;
      OpenFeatureFlag flag;
      flag.Clear(key);
      flag.type = parser.Type(0);
      flag.textValue = json;
      return Put(flag);
   }

   virtual void Resolve(const string key, const EvaluationContext &context, OpenFeatureFlag &flag)
   {
      int index = Find(key);
      if(index < 0)
      {
         flag.Fail("FLAG_NOT_FOUND");
         return;
      }
      flag = m_flags[index];
      flag.details.reason = "STATIC";
   }
};

#include "OpenFeatureOfrep.mqh"

class OpenFeatureClient
{
private:
   OpenFeatureOfrepProvider m_remote;
   OpenFeatureProvider *m_provider;
   EvaluationContext m_context;

   void Evaluate(const string key, const EvaluationContext &context,
                 const OpenFeatureJsonType expected, OpenFeatureFlag &flag)
   {
      flag.Clear(key);
      if(CheckPointer(m_provider) == POINTER_INVALID)
      {
         flag.details.reason = "DEFAULT";
         return;
      }

      m_provider.Resolve(key, context, flag);
      if(flag.details.errorCode != "")
         flag.Fail(flag.details.errorCode, flag.details.errorMessage);
      else if(flag.type == OF_JSON_INVALID && (flag.details.reason == "DEFAULT" || flag.details.reason == "DISABLED"))
         return;
      else if(flag.type != expected && !(expected == OF_JSON_OBJECT && flag.type == OF_JSON_ARRAY))
         flag.Fail("TYPE_MISMATCH");
      else if(flag.details.reason == "")
         flag.details.reason = "UNKNOWN";
   }

public:
   OpenFeatureClient() { m_provider = NULL; }

   bool Init(const string sdkKey, const string baseUrl = "https://rabbitquant.io", const int timeoutMs = 1000)
   {
      EvaluationContext empty;
      m_context.CopyFrom(empty);
      m_provider = GetPointer(m_remote);
      return m_remote.Configure(sdkKey, baseUrl, timeoutMs);
   }

   // The caller retains ownership of a custom provider.
   void SetProvider(OpenFeatureProvider *provider)
   {
      m_remote.Reset();
      EvaluationContext empty;
      m_context.CopyFrom(empty);
      m_provider = provider;
   }

   bool Refresh(const EvaluationContext &context)
   {
      m_context.CopyFrom(context);
      if(CheckPointer(m_provider) == POINTER_INVALID)
         return true;
      return m_provider.Refresh(context);
   }

   void GetBooleanDetails(const string key, const bool fallback, const EvaluationContext &context,
                         OpenFeatureBooleanDetails &details)
   {
      OpenFeatureFlag flag;
      Evaluate(key, context, OF_JSON_BOOLEAN, flag);
      details.value = flag.type == OF_JSON_INVALID ? fallback : flag.booleanValue;
      details.flagKey = key;
      details.reason = flag.details.reason;
      details.variant = flag.details.variant;
      details.errorCode = flag.details.errorCode;
      details.errorMessage = flag.details.errorMessage;
      details.flagMetadata = flag.details.flagMetadata;
   }

   void GetBooleanDetails(const string key, const bool fallback, OpenFeatureBooleanDetails &details)
   {
      GetBooleanDetails(key, fallback, m_context, details);
   }

   bool GetBooleanValue(const string key, const bool fallback, const EvaluationContext &context)
   {
      OpenFeatureBooleanDetails details;
      GetBooleanDetails(key, fallback, context, details);
      return details.value;
   }

   bool GetBooleanValue(const string key, const bool fallback)
   {
      return GetBooleanValue(key, fallback, m_context);
   }

   void GetDoubleDetails(const string key, const double fallback, const EvaluationContext &context,
                         OpenFeatureDoubleDetails &details)
   {
      OpenFeatureFlag flag;
      Evaluate(key, context, OF_JSON_NUMBER, flag);
      details.value = flag.type == OF_JSON_INVALID ? fallback : flag.numberValue;
      details.flagKey = key;
      details.reason = flag.details.reason;
      details.variant = flag.details.variant;
      details.errorCode = flag.details.errorCode;
      details.errorMessage = flag.details.errorMessage;
      details.flagMetadata = flag.details.flagMetadata;
   }

   void GetDoubleDetails(const string key, const double fallback, OpenFeatureDoubleDetails &details)
   {
      GetDoubleDetails(key, fallback, m_context, details);
   }

   double GetDoubleValue(const string key, const double fallback, const EvaluationContext &context)
   {
      OpenFeatureDoubleDetails details;
      GetDoubleDetails(key, fallback, context, details);
      return details.value;
   }

   double GetDoubleValue(const string key, const double fallback)
   {
      return GetDoubleValue(key, fallback, m_context);
   }

   void GetStringDetails(const string key, const string fallback, const EvaluationContext &context,
                         OpenFeatureStringDetails &details)
   {
      OpenFeatureFlag flag;
      Evaluate(key, context, OF_JSON_STRING, flag);
      details.value = flag.type == OF_JSON_INVALID ? fallback : flag.textValue;
      details.flagKey = key;
      details.reason = flag.details.reason;
      details.variant = flag.details.variant;
      details.errorCode = flag.details.errorCode;
      details.errorMessage = flag.details.errorMessage;
      details.flagMetadata = flag.details.flagMetadata;
   }

   void GetStringDetails(const string key, const string fallback, OpenFeatureStringDetails &details)
   {
      GetStringDetails(key, fallback, m_context, details);
   }

   string GetStringValue(const string key, const string fallback, const EvaluationContext &context)
   {
      OpenFeatureStringDetails details;
      GetStringDetails(key, fallback, context, details);
      return details.value;
   }

   string GetStringValue(const string key, const string fallback)
   {
      return GetStringValue(key, fallback, m_context);
   }

   void GetObjectDetails(const string key, const string fallback, const EvaluationContext &context,
                         OpenFeatureObjectDetails &details)
   {
      OpenFeatureFlag flag;
      Evaluate(key, context, OF_JSON_OBJECT, flag);
      details.value = flag.type == OF_JSON_INVALID ? fallback : flag.textValue;
      details.flagKey = key;
      details.reason = flag.details.reason;
      details.variant = flag.details.variant;
      details.errorCode = flag.details.errorCode;
      details.errorMessage = flag.details.errorMessage;
      details.flagMetadata = flag.details.flagMetadata;
   }

   void GetObjectDetails(const string key, const string fallback, OpenFeatureObjectDetails &details)
   {
      GetObjectDetails(key, fallback, m_context, details);
   }

   string GetObjectValue(const string key, const string fallback, const EvaluationContext &context)
   {
      OpenFeatureObjectDetails details;
      GetObjectDetails(key, fallback, context, details);
      return details.value;
   }

   string GetObjectValue(const string key, const string fallback)
   {
      return GetObjectValue(key, fallback, m_context);
   }
};

#endif
