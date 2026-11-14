{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT

  This file is part of NativeJson.
  See LICENSE and THIRD-PARTY-NOTICES.md in the repository root.
}
program NativeJson_Stream;

{$I NativeJson.inc}

{$APPTYPE CONSOLE}

uses
  {$IFDEF FPC}
  SysUtils,
  Classes,
  {$ELSE}
  System.SysUtils,
  System.Classes,
  {$ENDIF}
  NativeJson.Compat,
  Demo.Assert in '..\examples\Demos\Demo.Assert.pas',
  NativeJson.Dom.Value,
  NativeJson.Dom.Io,
  NativeJson.Main,
  NativeJson.Settings,
  NativeJson.Sequence,
  NativeJson.Stream;

type
  TItem = class
  private
    FId: Integer;
    FName: string;
    FTags: TArray<string>;
  published
    property Id: Integer read FId write FId;
    property Name: string read FName write FName;
    property Tags: TArray<string> read FTags write FTags;
  end;

const
  BufferSizes: array[0..6] of Integer = (1, 2, 3, 7, 64, 4093, 65536);

var
  Corpus: array of string;
  BadCorpus: array of string;

function Euro: string;
begin
  Result := Char($20AC);
end;

function Smile: string;
begin
  Result := Char($D83D) + Char($DE00);
end;

procedure BuildCorpus;
var
  I: Integer;
  procedure Add(const Text: string);
  begin
    SetLength(Corpus, Length(Corpus) + 1);
    Corpus[High(Corpus)] := Text;
  end;
  procedure Bad(const Text: string);
  begin
    SetLength(BadCorpus, Length(BadCorpus) + 1);
    BadCorpus[High(BadCorpus)] := Text;
  end;
begin
  Add('[]');
  Add('[ ]');
  Add('  [  ]  ');
  Add('[1]');
  Add('[1,2,3]');
  Add('[ 1 , 2 , 3 ]');
  Add('[-1.5e+10,0,0.25,1E3,-0,12345678901234567890]');
  Add('[true,false,null]');
  Add('[true , false , null ]');
  Add('["a","b"]');
  Add('[""]');
  Add('["a]b","c[d","e\"]f","g\\"]');
  Add('["\\\\","\\\"","\"\\"]');
  Add('[{"a":1},{"b":[1,2,{"c":null}]}]');
  Add('[[1,2],[3,[4,[5]]]]');
  Add('[{"k":"v]}"}]');
  Add('[{"a":{"b":{"c":{"d":[]}}}},{}]');
  Add('["ü😀€"]');
  Add('["caf' + Char($E9) + '","' + Euro + '","' + Smile + '"]');
  Add('[{"' + Euro + 'key":"' + Smile + 'value"}]');
  Add('[1,' + #13#10 + '2,' + #13#10 + '3]');
  Add('[1,' + #10 + '2,' + #10 + '3]');
  Add('[1,' + #13 + '2,' + #13 + '3]');
  Add('[/*c*/1,//line' + #13#10 + '2,/* ] */3]');
  Add('[{"a":/* } */1}]');
  Add('[{"a":1} // x ]' + #13#10 + ']');
  Add('/* head */ [1] // tail');
  Add('[1]trailing');
  Add('[' + #9 + '1' + #9 + ',' + #9 + '2' + #9 + ']');
  Add('[{"id":1,"tags":["a","b"],"nested":{"x":[true,false,null,1.5,"s"]}},' +
      '{"id":2,"tags":[],"nested":{}},' +
      '"plain string",12.5,true,null,[],{}]');
  Add('[{"a":"' + StringOfChar('x', 5000) + '"},"' + StringOfChar('y', 3000) + '"]');
  Add('[' + StringOfChar('[', 50) + StringOfChar(']', 50) + ']');
  for I := 0 to 9 do
    Add('[' + IntToStr(I) + ',' + IntToStr(I * 1000) + ',"item ' + IntToStr(I) + '"]');

  Bad('');
  Bad('   ');
  Bad('{}');
  Bad('1');
  Bad('"x"');
  Bad('[');
  Bad('[1');
  Bad('[1,');
  Bad('[1,]');
  Bad('[,1]');
  Bad('[1,,2]');
  Bad('[1 2]');
  Bad('[{"a":1]');
  Bad('["abc]');
  Bad('[tru]');
  Bad('[{]');
  Bad('[/*]');
  Bad('[}');
  Bad('[1,2}');
  Bad('[{"a":}]');
  Bad('[{"a" 1}]');
  Bad('[1/]');
  Bad('[nul]');
  Bad('[1.2.3]');
  Bad('["a" "b"]');
  Bad('[' + #1 + ']');
end;

function ToUtf8(const Text: string): TBytes;
begin
  Result := TEncoding.UTF8.GetBytes(Text);
end;

function BytesOf(const Values: array of Byte): TBytes;
var
  I: Integer;
begin
  SetLength(Result, Length(Values));
  for I := 0 to High(Values) do Result[I] := Values[I];
end;

function WithBom(const Bom: array of Byte; const Body: TBytes): TBytes;
var
  I: Integer;
begin
  SetLength(Result, Length(Bom) + Length(Body));
  for I := 0 to High(Bom) do Result[I] := Bom[I];
  if Length(Body) > 0 then Move(Body[0], Result[Length(Bom)], Length(Body));
end;

function ToUtf16(const Text: string; BigEndian: Boolean): TBytes;
var
  I: Integer;
  U: Word;
begin
  SetLength(Result, Length(Text) * 2);
  for I := 1 to Length(Text) do
  begin
    U := Word(Text[I]);
    if BigEndian then
    begin
      Result[(I - 1) * 2] := U shr 8;
      Result[(I - 1) * 2 + 1] := U and $FF;
    end
    else
    begin
      Result[(I - 1) * 2] := U and $FF;
      Result[(I - 1) * 2 + 1] := U shr 8;
    end;
  end;
end;

function ViaString(const Text: string; out Failed: Boolean): string;
var
  Seq: TJsonElementSequence;
  Item: TJsonValue;
begin
  Result := '';
  Failed := False;
  Seq := TJsonElementSequence.Create(Text);
  try
    try
      while Seq.NextItem(Item) do
        try
          Result := Result + DomToText(Item) + '|';
        finally
          Item.Free;
        end;
    except
      on E: Exception do Failed := True;
    end;
  finally
    Seq.Free;
  end;
end;

function ViaStream(const Bytes: TBytes; BufferSize: Integer; Json5: Boolean;
  out Failed: Boolean; out Message: string): string;
var
  Stream: TBytesStream;
  Seq: TJsonStreamElementSequence;
  Item: TJsonValue;
begin
  Result := '';
  Failed := False;
  Message := '';
  Stream := TBytesStream.Create(Bytes);
  try
    Seq := TJsonStreamElementSequence.Create(Stream, Json5, BufferSize);
    try
      try
        while Seq.NextItem(Item) do
          try
            Result := Result + DomToText(Item) + '|';
          finally
            Item.Free;
          end;
      except
        on E: Exception do
        begin
          Failed := True;
          Message := E.Message;
        end;
      end;
    finally
      Seq.Free;
    end;
  finally
    Stream.Free;
  end;
end;

procedure Step1_Basics;
var
  Failed: Boolean;
  Msg: string;
begin
  Section('1. Elements of an array, read from a stream');
  Check('numbers', '1|2|3|', ViaStream(ToUtf8('[1,2,3]'), 65536, False, Failed, Msg));
  Check('mixed', '{"a":1}|[1,2]|"s"|true|null|', ViaStream(ToUtf8('[{"a":1},[1,2],"s",true,null]'), 65536, False, Failed, Msg));
  Check('empty array', '', ViaStream(ToUtf8('[]'), 65536, False, Failed, Msg));
  Check('empty array is no failure', False, Failed);
  Check('one byte per read', '{"a":[1,2,{"b":"c"}]}|', ViaStream(ToUtf8('[{"a":[1,2,{"b":"c"}]}]'), 1, False, Failed, Msg));
  Check('brackets inside strings', '"a]b"|"c[d"|', ViaStream(ToUtf8('["a]b","c[d"]'), 1, False, Failed, Msg));
  Check('escaped quote before bracket', '"e\"]f"|', ViaStream(ToUtf8('["e\"]f"]'), 2, False, Failed, Msg));
  Check('escaped backslash before quote', '"g\\"|"h"|', ViaStream(ToUtf8('["g\\","h"]'), 1, False, Failed, Msg));
  Check('comments are skipped', '1|2|3|', ViaStream(ToUtf8('[/*c*/1,//line' + #10 + '2,/* ] */3]'), 3, False, Failed, Msg));
end;

procedure Step2_SameAsString;
var
  I, J: Integer;
  Expected, Received, Msg: string;
  StringFailed, StreamFailed: Boolean;
  Mismatches: Integer;
begin
  Section('2. Same result as the string reader, at every buffer size');
  Mismatches := 0;
  for I := 0 to High(Corpus) do
  begin
    Expected := ViaString(Corpus[I], StringFailed);
    for J := 0 to High(BufferSizes) do
    begin
      Received := ViaStream(ToUtf8(Corpus[I]), BufferSizes[J], False, StreamFailed, Msg);
      if (Expected <> Received) or (StringFailed <> StreamFailed) then
      begin
        Inc(Mismatches);
        Check(Format('corpus %d, buffer %d', [I, BufferSizes[J]]), Expected, Received);
        if StringFailed <> StreamFailed then Show('failed', Msg);
      end;
    end;
  end;
  Check(Format('%d inputs x %d buffer sizes', [Length(Corpus), Length(BufferSizes)]), 0, Mismatches);
end;

procedure Step3_Encodings;
var
  I, J: Integer;
  Expected, Received, Msg: string;
  StringFailed, StreamFailed: Boolean;
  Mismatches: Integer;
  Variants: array[0..3] of TBytes;
begin
  Section('3. UTF-8 with and without BOM, UTF-16 with BOM');
  Mismatches := 0;
  for I := 0 to High(Corpus) do
  begin
    Expected := ViaString(Corpus[I], StringFailed);
    Variants[0] := WithBom([$EF, $BB, $BF], ToUtf8(Corpus[I]));
    Variants[1] := WithBom([$FF, $FE], ToUtf16(Corpus[I], False));
    Variants[2] := WithBom([$FE, $FF], ToUtf16(Corpus[I], True));
    Variants[3] := ToUtf8(Corpus[I]);
    for J := 0 to High(Variants) do
    begin
      Received := ViaStream(Variants[J], 3, False, StreamFailed, Msg);
      if (Expected <> Received) or (StringFailed <> StreamFailed) then
      begin
        Inc(Mismatches);
        Check(Format('corpus %d, variant %d', [I, J]), Expected, Received);
      end;
    end;
  end;
  Check('all encodings, buffer 3', 0, Mismatches);
  ViaStream(WithBom([$EF, $BB, $BF], nil), 8, False, StreamFailed, Msg);
  CheckContains('only a BOM is empty input', 'Empty JSON input', Msg);
end;

procedure Step4_Malformed;
var
  I, J: Integer;
  Msg: string;
  StringFailed, StreamFailed: Boolean;
  Missed: Integer;
begin
  Section('4. Malformed input fails like the string reader');
  Missed := 0;
  for I := 0 to High(BadCorpus) do
  begin
    ViaString(BadCorpus[I], StringFailed);
    for J := 0 to High(BufferSizes) do
    begin
      ViaStream(ToUtf8(BadCorpus[I]), BufferSizes[J], False, StreamFailed, Msg);
      if StringFailed <> StreamFailed then
      begin
        Inc(Missed);
        Show(Format('input %d "%s", buffer %d', [I, BadCorpus[I], BufferSizes[J]]),
          'string reader failed=' + BoolToStr(StringFailed, True) + ', stream reader failed=' + BoolToStr(StreamFailed, True) + ' ' + Msg);
      end;
    end;
  end;
  Check(Format('%d malformed inputs x %d buffer sizes', [Length(BadCorpus), Length(BufferSizes)]), 0, Missed);
  ViaStream(ToUtf8('[1,2,{"a":}]'), 7, False, StreamFailed, Msg);
  CheckTrue('error names the element', Pos('Element 2', Msg) = 1, Msg);
  ViaStream(ToUtf8('[1,' + #10 + '2,' + #10 + '{"a":}]'), 7, False, StreamFailed, Msg);
  CheckContains('error names the line', 'starting at line 3', Msg);
  ViaStream(ToUtf8('{"a":1}'), 7, False, StreamFailed, Msg);
  CheckContains('top level must be an array', 'top level', Msg);
  ViaStream(ToUtf8(''), 7, False, StreamFailed, Msg);
  CheckContains('empty input', 'Empty JSON input', Msg);
end;

procedure Step5_Json5;
var
  Failed: Boolean;
  Msg: string;
begin
  Section('5. JSON5');
  Check('single quotes hide brackets', '"a]b"|', ViaStream(ToUtf8('[' + '''a]b''' + ']'), 1, True, Failed, Msg));
  Check('single quotes are no strings in plain JSON', True, (ViaStream(ToUtf8('[' + '''a]b''' + ']'), 1, False, Failed, Msg) = '') and Failed);
  Check('trailing comma', '1|2|', ViaStream(ToUtf8('[1,2,]'), 2, True, Failed, Msg));
  Check('trailing comma is an error in plain JSON', True, (ViaStream(ToUtf8('[1,2,]'), 2, False, Failed, Msg) = '1|2|') and Failed);
  Check('unquoted key and trailing comma', '{"a":1}|', ViaStream(ToUtf8('[{a: 1,}]'), 3, True, Failed, Msg));
  Check('comment between elements', '1|2|', ViaStream(ToUtf8('[1, // one' + #10 + ' 2]'), 3, True, Failed, Msg));
end;

procedure Step6_Limits;
var
  Failed: Boolean;
  Msg: string;
  Stream: TBytesStream;
  Seq: TJsonStreamElementSequence;
  Item: TJsonValue;
begin
  Section('6. Limits');
  Stream := TBytesStream.Create(ToUtf8('[1,"' + StringOfChar('x', 100) + '",2]'));
  try
    Seq := TJsonStreamElementSequence.Create(Stream, False, 16);
    try
      Seq.MaxElementLength := 50;
      Check('small element passes', True, Seq.NextItem(Item));
      Item.Free;
      Msg := '';
      try
        Seq.NextItem(Item);
        Item.Free;
      except
        on E: EJsonSequenceError do Msg := E.Message;
      end;
      CheckContains('element above MaxElementLength is rejected', 'MaxElementLength', Msg);
      Check('sequence is finished after the error', False, Seq.NextItem(Item));
    finally
      Seq.Free;
    end;
  finally
    Stream.Free;
  end;
  Check('limit 0 means no limit', '"' + StringOfChar('x', 100) + '"|',
    ViaStream(ToUtf8('["' + StringOfChar('x', 100) + '"]'), 16, False, Failed, Msg));
end;

function BuildItems(Count: Integer): string;
var
  SB: TJsonStringBuilder;
  I: Integer;
begin
  SB := TJsonStringBuilder.Create;
  try
    SB.Append('[');
    for I := 1 to Count do
    begin
      if I > 1 then SB.Append(',');
      SB.Append('{"Id":').Append(I).Append(',"Name":"Item ').Append(I).Append(' ').Append(Euro);
      SB.Append('","Tags":["a","b ] c"]}');
    end;
    SB.Append(']');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

procedure Step7_Objects;
var
  Text: string;
  Stream: TBytesStream;
  Count, IdSum, TagCount: Integer;
  LastName: string;
  FileName: string;
  Settings: TJsonSettings;
  Bytes: TBytes;
  FileStream: TFileStream;
begin
  Section('7. Object mapping');
  Text := BuildItems(5000);
  Stream := TBytesStream.Create(ToUtf8(Text));
  try
    IdSum := 0;
    TagCount := 0;
    LastName := '';
    Count := JsonConvert.DeserializeSequenceIncremental<TItem>(Stream,
      procedure(P: TItem)
      begin
        try
          IdSum := IdSum + P.Id;
          TagCount := TagCount + Length(P.Tags);
          LastName := P.Name;
        finally
          P.Free;
        end;
      end);
  finally
    Stream.Free;
  end;
  Check('5000 elements', 5000, Count);
  Check('sum of the ids', 12502500, IdSum);
  Check('tags', 10000, TagCount);
  Check('last name', 'Item 5000 ' + Euro, LastName);

  IdSum := 0;
  Count := JsonConvert.DeserializeSequence<TItem>(Text,
    procedure(P: TItem)
    begin
      IdSum := IdSum + P.Id;
      P.Free;
    end);
  Check('string reader, same count', 5000, Count);
  Check('string reader, same sum', 12502500, IdSum);

  FileName := ExtractFilePath(ParamStr(0)) + 'NativeJson_Stream.tmp.json';
  Bytes := ToUtf8(Text);
  FileStream := TFileStream.Create(FileName, fmCreate);
  try
    FileStream.Write(Bytes[0], Length(Bytes));
  finally
    FileStream.Free;
  end;
  try
    IdSum := 0;
    Count := JsonConvert.DeserializeSequenceFromFileIncremental<TItem>(FileName,
      procedure(P: TItem)
      begin
        IdSum := IdSum + P.Id;
        P.Free;
      end);
    Check('file, count', 5000, Count);
    Check('file, sum of the ids', 12502500, IdSum);
  finally
    DeleteFile(FileName);
  end;

  Stream := TBytesStream.Create(ToUtf8('[{"Id":1,"Name":"a"},{"Id":2,"Name":"b",}]'));
  Settings := TJsonSettings.Create;
  try
    Settings.Json5 := True;
    IdSum := 0;
    Count := JsonConvert.DeserializeSequenceIncremental<TItem>(Stream,
      procedure(P: TItem)
      begin
        IdSum := IdSum + P.Id;
        P.Free;
      end, Settings);
    Check('Settings.Json5 is used', 2, Count);
    Check('Settings.Json5, ids', 3, IdSum);
  finally
    Settings.Free;
    Stream.Free;
  end;

  Stream := TBytesStream.Create(ToUtf8('{"a":1}'));
  try
    CheckError('an object at the top is not an array',
      procedure
      begin
        JsonConvert.DeserializeSequenceIncremental<TItem>(Stream,
          procedure(P: TItem)
          begin
            P.Free;
          end);
      end);
  finally
    Stream.Free;
  end;

  Stream := TBytesStream.Create(ToUtf8('[]'));
  try
    Check('empty array', 0, JsonConvert.DeserializeSequenceIncremental<TItem>(Stream,
      procedure(P: TItem)
      begin
        P.Free;
      end));
  finally
    Stream.Free;
  end;
end;

procedure Step8_Position;
var
  Stream: TBytesStream;
  Seq: TJsonStreamElementSequence;
  Item: TJsonValue;
  Prefix: TBytes;
  Body: TBytes;
begin
  Section('8. Reading starts at the current position');
  Prefix := ToUtf8('HEADER');
  Body := ToUtf8('[7,8]');
  Stream := TBytesStream.Create(nil);
  try
    Stream.Write(Prefix[0], Length(Prefix));
    Stream.Write(Body[0], Length(Body));
    Stream.Position := Length(Prefix);
    Seq := TJsonStreamElementSequence.Create(Stream);
    try
      Check('first', True, Seq.NextItem(Item));
      Check('value', '7', DomToText(Item));
      Item.Free;
      Check('second', True, Seq.NextItem(Item));
      Item.Free;
      Check('end', False, Seq.NextItem(Item));
      Check('Index counts the elements', 2, Seq.Index);
    finally
      Seq.Free;
    end;
  finally
    Stream.Free;
  end;
end;

procedure Step9_InvalidUtf8;
var
  J, K: Integer;
  Failed: Boolean;
  Msg, Expected, Received: string;
  Cases: array[0..4] of TBytes;
  Wanted: array[0..4] of string;
  Mismatches: Integer;
begin
  Section('9. Invalid UTF-8 becomes U+FFFD, at every buffer size');
  Cases[0] := BytesOf([$5B, $22, $61, $FF, $62, $22, $5D]);
  Wanted[0] := '"a' + Char($FFFD) + 'b"|';
  Cases[1] := BytesOf([$5B, $22, $61, $80, $62, $22, $5D]);
  Wanted[1] := '"a' + Char($FFFD) + 'b"|';
  Cases[2] := BytesOf([$5B, $22, $61, $E2, $62, $22, $5D]);
  Wanted[2] := '"a' + Char($FFFD) + 'b"|';
  Cases[3] := BytesOf([$5B, $22, $C0, $80, $22, $5D]);
  Wanted[3] := '"' + Char($FFFD) + Char($FFFD) + '"|';
  Cases[4] := BytesOf([$5B, $22, $61, $22, $2C, $22, $E2, $82, $AC, $22, $5D]);
  Wanted[4] := '"a"|"' + Euro + '"|';
  Mismatches := 0;
  for K := 0 to High(Cases) do
  begin
    Expected := Wanted[K];
    for J := 0 to High(BufferSizes) do
    begin
      Received := ViaStream(Cases[K], BufferSizes[J], False, Failed, Msg);
      if (Received <> Expected) or Failed then
      begin
        Inc(Mismatches);
        Check(Format('case %d, buffer %d', [K, BufferSizes[J]]), Expected, Received);
      end;
    end;
  end;
  Check('5 byte sequences x 7 buffer sizes', 0, Mismatches);
end;

begin
  try
    Title('NativeJson stream input');
    BuildCorpus;
    Step1_Basics;
    Step2_SameAsString;
    Step3_Encodings;
    Step4_Malformed;
    Step5_Json5;
    Step6_Limits;
    Step7_Objects;
    Step8_Position;
    Step9_InvalidUtf8;
    ExitCode := Summary;
  except
    on E: Exception do
    begin
      Writeln('ABORTED: ', E.ClassName, ': ', E.Message);
      ExitCode := 2;
    end;
  end;
  if ParamCount = 0 then
  begin
    Writeln;
    Writeln('Press Enter ...');
    Readln;
  end;
end.
