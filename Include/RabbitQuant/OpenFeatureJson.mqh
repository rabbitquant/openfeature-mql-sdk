#ifndef RABBITQUANT_OPENFEATURE_JSON_MQH
#define RABBITQUANT_OPENFEATURE_JSON_MQH

enum OpenFeatureJsonType
{
   OF_JSON_INVALID, OF_JSON_NULL, OF_JSON_BOOLEAN, OF_JSON_NUMBER,
   OF_JSON_STRING, OF_JSON_OBJECT, OF_JSON_ARRAY
};

string OpenFeatureJsonQuote(const string value)
{
   string result = "\"";
   const string hex = "0123456789abcdef";
   for(int i = 0; i < StringLen(value); i++)
   {
      ushort code = StringGetCharacter(value, i);
      if(code == 34 || code == 92)
         result += "\\" + StringSubstr(value, i, 1);
      else if(code < 32)
         result += "\\u00" + StringSubstr(hex, code / 16, 1) + StringSubstr(hex, code % 16, 1);
      else
         result += StringSubstr(value, i, 1);
   }
   return result + "\"";
}

struct OpenFeatureJsonNode
{
   OpenFeatureJsonType type;
   string name;
   string decoded;
   int start;
   int end;
   int child;
   int next;
};

class OpenFeatureJson
{
private:
   OpenFeatureJsonNode m_nodes[];
   string m_source;
   int m_pos;
   int m_length;

   ushort Peek() const
   {
      if(m_pos >= m_length)
         return 0;
      return StringGetCharacter(m_source, m_pos);
   }

   bool Consume(const ushort code)
   {
      if(m_pos >= m_length || Peek() != code)
         return false;
      m_pos++;
      return true;
   }

   void Space()
   {
      while(Peek() == 32 || Peek() == 9 || Peek() == 10 || Peek() == 13)
         m_pos++;
   }

   bool HexUnit(ushort &unit)
   {
      unit = 0;
      for(int i = 0; i < 4; i++)
      {
         ushort code = Peek();
         int digit;
         if(code >= 48 && code <= 57)
            digit = code - 48;
         else if(code >= 65 && code <= 70)
            digit = code - 65 + 10;
         else if(code >= 97 && code <= 102)
            digit = code - 97 + 10;
         else
            return false;
         unit = (ushort)(unit * 16 + digit);
         m_pos++;
      }
      return true;
   }

   bool ReadString(string &value)
   {
      if(!Consume(34))
         return false;
      value = "";
      int start = m_pos;
      while(m_pos < m_length)
      {
         ushort code = Peek();
         if(code == 34 || code == 92)
         {
            if(m_pos > start)
               value += StringSubstr(m_source, start, m_pos - start);
            m_pos++;
            if(code == 34)
               return true;

            ushort escape = Peek();
            m_pos++;
            switch(escape)
            {
               case 34: case 47: case 92: value += ShortToString(escape); break;
               case 98: value += ShortToString(8); break;
               case 102: value += ShortToString(12); break;
               case 110: value += "\n"; break;
               case 114: value += "\r"; break;
               case 116: value += "\t"; break;
               case 117:
               {
                  ushort unit;
                  if(!HexUnit(unit) || (unit >= 0xDC00 && unit <= 0xDFFF))
                     return false;
                  if(unit >= 0xD800 && unit <= 0xDBFF)
                  {
                     ushort low;
                     if(!Consume(92) || !Consume(117) || !HexUnit(low) ||
                        low < 0xDC00 || low > 0xDFFF)
                        return false;
                     ushort pair[2];
                     pair[0] = unit;
                     pair[1] = low;
                     value += ShortArrayToString(pair, 0, 2);
                  }
                  else
                     value += ShortToString(unit);
                  break;
               }
               default: return false;
            }
            start = m_pos;
         }
         else
         {
            if(code < 32)
               return false;
            m_pos++;
         }
      }
      return false;
   }

   bool Digits()
   {
      int start = m_pos;
      while(Peek() >= 48 && Peek() <= 57)
         m_pos++;
      return m_pos != start;
   }

   bool ReadNumber()
   {
      Consume(45);
      if(!Consume(48) && !Digits())
         return false;
      if(Consume(46) && !Digits())
         return false;
      if(Consume(101) || Consume(69))
      {
         if(!Consume(43))
            Consume(45);
         return Digits();
      }
      return true;
   }

   bool Literal(const string word)
   {
      int length = StringLen(word);
      if(StringSubstr(m_source, m_pos, length) != word)
         return false;
      m_pos += length;
      return true;
   }

   bool ReadChildren(const int node, const bool object, const int depth)
   {
      ushort close = object ? 125 : 93;
      m_pos++;
      Space();
      if(Consume(close))
         return true;
      int previous = -1;
      do
      {
         Space();
         string name = "";
         if(object)
         {
            if(!ReadString(name))
               return false;
            Space();
            if(!Consume(58))
               return false;
         }
         int child = ReadValue(depth + 1);
         if(child < 0)
            return false;
         m_nodes[child].name = name;
         if(previous < 0)
            m_nodes[node].child = child;
         else
            m_nodes[previous].next = child;
         previous = child;
         Space();
      }
      while(Consume(44));
      return Consume(close);
   }

   int ReadValue(const int depth)
   {
      Space();
      if(depth > 64 || m_pos >= m_length)
         return -1;
      int index = ArraySize(m_nodes);
      if(ArrayResize(m_nodes, index + 1, 128) != index + 1)
         return -1;
      m_nodes[index].start = m_pos;
      m_nodes[index].child = -1;
      m_nodes[index].next = -1;
      bool valid;
      switch(Peek())
      {
         case 123:
            m_nodes[index].type = OF_JSON_OBJECT;
            valid = ReadChildren(index, true, depth);
            break;
         case 91:
            m_nodes[index].type = OF_JSON_ARRAY;
            valid = ReadChildren(index, false, depth);
            break;
         case 34:
            m_nodes[index].type = OF_JSON_STRING;
            valid = ReadString(m_nodes[index].decoded);
            break;
         case 116: case 102:
            m_nodes[index].type = OF_JSON_BOOLEAN;
            valid = Literal("true") || Literal("false");
            break;
         case 110:
            m_nodes[index].type = OF_JSON_NULL;
            valid = Literal("null");
            break;
         default:
            m_nodes[index].type = OF_JSON_NUMBER;
            valid = ReadNumber();
      }
      m_nodes[index].end = m_pos;
      return valid ? index : -1;
   }

public:
   bool Parse(const string source)
   {
      ArrayResize(m_nodes, 0);
      m_source = source;
      m_pos = 0;
      m_length = StringLen(source);
      int root = ReadValue(0);
      Space();
      return root == 0 && m_pos == m_length;
   }

   OpenFeatureJsonType Type(const int index) const
   {
      if(index < 0)
         return OF_JSON_INVALID;
      return m_nodes[index].type;
   }

   int Child(const int index) const { return m_nodes[index].child; }
   int Next(const int index) const { return m_nodes[index].next; }

   int Member(const int index, const string name) const
   {
      for(int child = Child(index); child >= 0; child = Next(child))
         if(m_nodes[child].name == name)
            return child;
      return -1;
   }

   string Text(const int index) const { return m_nodes[index].decoded; }

   string Raw(const int index) const
   {
      return StringSubstr(m_source, m_nodes[index].start, m_nodes[index].end - m_nodes[index].start);
   }
};

#endif
