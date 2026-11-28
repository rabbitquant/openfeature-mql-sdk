#ifndef RABBITQUANT_OPENFEATURE_OFREP_MQH
#define RABBITQUANT_OPENFEATURE_OFREP_MQH

class OpenFeatureOfrepTransport
{
public:
   virtual int Post(const string url, const string headers, const int timeoutMs,
                    const string body, string &response, int &terminalError) = 0;
};

class OpenFeatureWebRequestTransport : public OpenFeatureOfrepTransport
{
public:
   virtual int Post(const string url, const string headers, const int timeoutMs,
                    const string body, string &response, int &terminalError)
   {
      if(MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_PROGRAM_TYPE) == PROGRAM_INDICATOR)
      {
         terminalError = 0;
         return -1;
      }

      uchar utf8[];
      int length = StringToCharArray(body, utf8, 0, WHOLE_ARRAY, CP_UTF8) - 1;
      char request[], result[];
      if(length < 0 || ArrayResize(request, length) != length)
      {
         terminalError = 0;
         return -1;
      }
      for(int i = 0; i < length; i++)
         request[i] = (char)utf8[i];

      string responseHeaders;
      ResetLastError();
      int status = WebRequest("POST", url, headers, timeoutMs, request, result, responseHeaders);
      terminalError = status == -1 ? GetLastError() : 0;
      if(status != -1 && ArraySize(result) > 0)
      {
         if(ArrayResize(utf8, ArraySize(result)) != ArraySize(result))
            return -1;
         for(int i = 0; i < ArraySize(result); i++)
            utf8[i] = (uchar)result[i];
         response = CharArrayToString(utf8, 0, ArraySize(utf8), CP_UTF8);
      }
      return status;
   }
};

class OpenFeatureOfrepProvider : public OpenFeatureProvider
{
private:
   OpenFeatureWebRequestTransport m_nativeTransport;
   OpenFeatureOfrepTransport *m_transport;
   OpenFeatureFlag m_flags[];
   string m_url;
   string m_headers;
   int m_timeoutMs;
   bool m_ready;
   string m_contextJson;
   string m_errorCode;
   string m_errorMessage;

   bool FailRefresh(const string code, const string message)
   {
      ArrayResize(m_flags, 0);
      m_ready = false;
      m_errorCode = code;
      m_errorMessage = message;
      return false;
   }

   bool OptionalText(const OpenFeatureJson &json, const int node, const string field, string &output)
   {
      int index = json.Member(node, field);
      if(json.Type(index) == OF_JSON_INVALID || json.Type(index) == OF_JSON_NULL)
         return true;
      if(json.Type(index) != OF_JSON_STRING)
         return false;
      output = json.Text(index);
      return true;
   }

   bool ReadFlag(const OpenFeatureJson &json, const int node, OpenFeatureFlag &flag)
   {
      if(json.Type(node) != OF_JSON_OBJECT)
         return false;
      int key = json.Member(node, "key");
      if(json.Type(key) != OF_JSON_STRING || json.Text(key) == "")
         return false;
      flag.Clear(json.Text(key));
      if(!OptionalText(json, node, "reason", flag.details.reason) ||
         !OptionalText(json, node, "variant", flag.details.variant) ||
         !OptionalText(json, node, "errorCode", flag.details.errorCode) ||
         !OptionalText(json, node, "errorDetails", flag.details.errorMessage))
         return false;

      int metadata = json.Member(node, "metadata");
      if(json.Type(metadata) == OF_JSON_OBJECT)
         flag.details.flagMetadata = json.Raw(metadata);
      else if(json.Type(metadata) != OF_JSON_INVALID && json.Type(metadata) != OF_JSON_NULL)
         return false;

      if(flag.details.errorCode != "")
         return true;

      int value = json.Member(node, "value");
      switch(json.Type(value))
      {
         case OF_JSON_INVALID: case OF_JSON_NULL:
            return flag.details.reason == "DISABLED";
         case OF_JSON_BOOLEAN:
            flag.booleanValue = json.Raw(value) == "true";
            break;
         case OF_JSON_NUMBER:
            flag.numberValue = StringToDouble(json.Raw(value));
            if(!MathIsValidNumber(flag.numberValue))
            {
               flag.Fail("PARSE_ERROR", "Flag number is outside the supported range");
               return true;
            }
            break;
         case OF_JSON_STRING:
            flag.textValue = json.Text(value);
            break;
         case OF_JSON_OBJECT: case OF_JSON_ARRAY:
            flag.textValue = json.Raw(value);
            break;
      }
      flag.type = json.Type(value);
      return true;
   }

   bool ReadSnapshot(const string payload)
   {
      OpenFeatureJson json;
      if(!json.Parse(payload) || json.Type(0) != OF_JSON_OBJECT)
         return false;
      int flagListNode = json.Member(0, "flags");
      if(json.Type(flagListNode) != OF_JSON_ARRAY)
         return false;

      OpenFeatureFlag snapshot[];
      for(int node = json.Child(flagListNode); node >= 0; node = json.Next(node))
      {
         OpenFeatureFlag flag;
         if(!ReadFlag(json, node, flag))
            return false;
         int size = ArraySize(snapshot);
         for(int i = 0; i < size; i++)
            if(snapshot[i].details.flagKey == flag.details.flagKey)
               return false;
         if(ArrayResize(snapshot, size + 1, 32) != size + 1)
            return false;
         snapshot[size] = flag;
      }
      // The terminal serializes event handlers. Commit only after parsing every flag.
      int count = ArraySize(snapshot);
      if(ArrayResize(m_flags, count, 32) != count)
         return false;
      for(int i = 0; i < count; i++)
         m_flags[i] = snapshot[i];
      return true;
   }

public:
   OpenFeatureOfrepProvider() { m_transport = NULL; Reset(); }

   void Reset()
   {
      m_url = "";
      m_headers = "";
      m_contextJson = "";
      FailRefresh("PROVIDER_NOT_READY", "No successful OFREP refresh");
   }

   void SetTransport(OpenFeatureOfrepTransport *transport)
   {
      m_transport = transport;
      m_contextJson = "";
      FailRefresh("PROVIDER_NOT_READY", "No successful OFREP refresh");
   }

   bool Configure(const string sdkKey, string baseUrl, const int timeoutMs)
   {
      Reset();
      while(StringLen(baseUrl) > 0 && StringGetCharacter(baseUrl, StringLen(baseUrl) - 1) == 47)
         baseUrl = StringSubstr(baseUrl, 0, StringLen(baseUrl) - 1);
      if(sdkKey == "" || StringFind(sdkKey, "\r") >= 0 || StringFind(sdkKey, "\n") >= 0 ||
         timeoutMs <= 0 || (StringFind(baseUrl, "https://") != 0 &&
         baseUrl != "http://127.0.0.1" && StringFind(baseUrl, "http://127.0.0.1:") != 0))
         return FailRefresh("GENERAL", "Invalid OFREP configuration");

      m_url = baseUrl + "/ofrep/v1/evaluate/flags";
      m_headers = "Content-Type: application/json\r\nAccept: application/json\r\nAuthorization: Bearer " + sdkKey + "\r\n";
      m_timeoutMs = timeoutMs;
      return true;
   }

   virtual bool Refresh(const EvaluationContext &context)
   {
      m_contextJson = context.ToJson();
      if(m_url == "")
         return false;

      OpenFeatureOfrepTransport *transport = m_transport;
      if(CheckPointer(transport) == POINTER_INVALID)
         transport = GetPointer(m_nativeTransport);
      string response = "";
      int terminalError = 0;
      int status = transport.Post(m_url, m_headers, m_timeoutMs,
                                  "{\"context\":" + m_contextJson + "}", response, terminalError);
      if(status < 0)
         return FailRefresh("GENERAL", "OFREP WebRequest failed (terminal error " + IntegerToString(terminalError) + ")");
      if(status != 200)
      {
         const string message = "OFREP refresh returned HTTP " + IntegerToString(status);
         return FailRefresh(status == 400 ? "INVALID_CONTEXT" : "GENERAL", message);
      }
      if(!ReadSnapshot(response))
         return FailRefresh("PARSE_ERROR", "Invalid OFREP bulk response");

      m_ready = true;
      m_errorCode = "";
      m_errorMessage = "";
      return true;
   }

   virtual void Resolve(const string key, const EvaluationContext &context, OpenFeatureFlag &flag)
   {
      if(m_contextJson != "" && m_contextJson != context.ToJson())
      {
         flag.Fail("PROVIDER_NOT_READY", "The requested context has no OFREP snapshot");
         return;
      }
      if(!m_ready)
      {
         flag.Fail(m_errorCode, m_errorMessage);
         return;
      }
      for(int i = 0; i < ArraySize(m_flags); i++)
      {
         if(m_flags[i].details.flagKey == key)
         {
            flag = m_flags[i];
            return;
         }
      }
      flag.Fail("FLAG_NOT_FOUND");
   }
};

#endif
