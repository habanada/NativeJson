{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT

  This file is part of NativeJson.
  See LICENSE and THIRD-PARTY-NOTICES.md in the repository root.
}
unit NativeJson.Stream;

interface

{$I NativeJson.inc}

uses
  {$IFDEF FPC}
  SysUtils,
  Classes,
  {$ELSE}
  System.SysUtils,
  System.Classes,
  {$ENDIF}
  NativeJson.Core.Reader,
  NativeJson.Dom.Value,
  NativeJson.Dom.Io,
  NativeJson.Sequence;

const
  DefaultStreamBufferSize = 65536;
  DefaultMaxElementLength = 67108864;

type
  TJsonStreamElementSequence = class
  private
    FStream: TStream;
    FReadSize: Integer;
    FRaw: TBytes;
    FRawLen: Integer;
    FChars: array of Char;
    FCharPos: Integer;
    FCharLen: Integer;
    FEof: Boolean;
    FEncodingKnown: Boolean;
    FUtf16: Boolean;
    FBigEndian: Boolean;
    FPrevCR: Boolean;
    FLine: Integer;
    FElementLine: Integer;
    FIndex: Integer;
    FStarted: Boolean;
    FDone: Boolean;
    FNeedSeparator: Boolean;
    FJson5: Boolean;
    FMaxElementLength: Integer;
    FText: string;
    FTextLen: Integer;
    FStop: array[0..127] of Boolean;
    function ReadRaw: Boolean;
    procedure DropRaw(Count: Integer);
    procedure DetectEncoding;
    procedure DecodeUtf8(AtEof: Boolean);
    procedure DecodeUtf16(AtEof: Boolean);
    function FillChars: Boolean;
    function NextChar(out C: Char): Boolean;
    function PeekChar(out C: Char): Boolean;
    procedure CountLine(C: Char);
    procedure Fail(const Msg: string);
    procedure AppendRun(P: PChar; Count: Integer);
    procedure AppendChar(C: Char);
    function IsSpace(C: Char): Boolean;
    procedure SkipComment;
    function SkipToToken(out C: Char): Boolean;
    procedure CollectString(Quote: Char);
    procedure CollectComment;
    procedure CollectScalar;
    procedure CollectContainer;
    procedure CollectElement(First: Char);
    function ParseElement: TJsonValue;
    procedure Start;
  public
    constructor Create(AStream: TStream; AJson5: Boolean = False;
      ABufferSize: Integer = DefaultStreamBufferSize);
    function NextItem(out Element: TJsonValue): Boolean;
    property Index: Integer read FIndex;
    property Line: Integer read FLine;
    property MaxElementLength: Integer read FMaxElementLength write FMaxElementLength;
  end;

implementation

constructor TJsonStreamElementSequence.Create(AStream: TStream; AJson5: Boolean;
  ABufferSize: Integer);
begin
  inherited Create;
  if AStream = nil then raise EArgumentNilException.Create('AStream');
  if ABufferSize < 1 then ABufferSize := 1;
  FStream := AStream;
  FReadSize := ABufferSize;
  SetLength(FRaw, ABufferSize + 4);
  SetLength(FChars, ABufferSize + 5);
  FJson5 := AJson5;
  FMaxElementLength := DefaultMaxElementLength;
  FLine := 1;
  FStop[Ord('"')] := True;
  FStop[Ord('{')] := True;
  FStop[Ord('[')] := True;
  FStop[Ord('}')] := True;
  FStop[Ord(']')] := True;
  FStop[Ord('/')] := True;
  FStop[Ord(#10)] := True;
  FStop[Ord(#13)] := True;
  if AJson5 then FStop[Ord('''')] := True;
end;

function TJsonStreamElementSequence.ReadRaw: Boolean;
var
  Want, Count: Integer;
begin
  if FEof then Exit(False);
  Want := Length(FRaw) - FRawLen;
  if Want > FReadSize then Want := FReadSize;
  Count := FStream.Read(FRaw[FRawLen], Want);
  if Count <= 0 then
  begin
    FEof := True;
    Exit(False);
  end;
  Inc(FRawLen, Count);
  Result := True;
end;

procedure TJsonStreamElementSequence.DropRaw(Count: Integer);
begin
  if Count <= 0 then Exit;
  if FRawLen > Count then Move(FRaw[Count], FRaw[0], FRawLen - Count);
  Dec(FRawLen, Count);
end;

procedure TJsonStreamElementSequence.DetectEncoding;
begin
  FEncodingKnown := True;
  while (FRawLen < 3) and ReadRaw do;
  if (FRawLen >= 3) and (FRaw[0] = $EF) and (FRaw[1] = $BB) and (FRaw[2] = $BF) then
    DropRaw(3)
  else if (FRawLen >= 2) and (FRaw[0] = $FF) and (FRaw[1] = $FE) then
  begin
    FUtf16 := True;
    FBigEndian := False;
    DropRaw(2);
  end
  else if (FRawLen >= 2) and (FRaw[0] = $FE) and (FRaw[1] = $FF) then
  begin
    FUtf16 := True;
    FBigEndian := True;
    DropRaw(2);
  end;
end;

procedure TJsonStreamElementSequence.DecodeUtf8(AtEof: Boolean);
var
  I, N, Need, J, Avail: Integer;
  B, B2: Byte;
  Code: Cardinal;
  Valid: Boolean;
begin
  I := 0;
  N := 0;
  while I < FRawLen do
  begin
    B := FRaw[I];
    if B < $80 then
    begin
      FChars[N] := Char(B);
      Inc(N);
      Inc(I);
      Continue;
    end;
    if (B >= $C2) and (B <= $DF) then
    begin
      Need := 1;
      Code := B and $1F;
    end
    else if (B >= $E0) and (B <= $EF) then
    begin
      Need := 2;
      Code := B and $0F;
    end
    else if (B >= $F0) and (B <= $F4) then
    begin
      Need := 3;
      Code := B and $07;
    end
    else
    begin
      FChars[N] := #$FFFD;
      Inc(N);
      Inc(I);
      Continue;
    end;
    if I + Need >= FRawLen then
    begin
      if not AtEof then Break;
      Avail := FRawLen - I - 1;
      J := 1;
      while (J <= Avail) and ((FRaw[I + J] and $C0) = $80) do Inc(J);
      FChars[N] := #$FFFD;
      Inc(N);
      Inc(I, J);
      Continue;
    end;
    Valid := True;
    J := 1;
    while J <= Need do
    begin
      B2 := FRaw[I + J];
      if (B2 and $C0) <> $80 then
      begin
        Valid := False;
        Break;
      end;
      Code := (Code shl 6) or (B2 and $3F);
      Inc(J);
    end;
    if not Valid then
    begin
      FChars[N] := #$FFFD;
      Inc(N);
      Inc(I, J);
      Continue;
    end;
    Inc(I, Need + 1);
    if ((Need = 2) and (Code < $800)) or ((Need = 3) and (Code < $10000)) or
       ((Code >= $D800) and (Code <= $DFFF)) or (Code > $10FFFF) then
    begin
      FChars[N] := #$FFFD;
      Inc(N);
    end
    else if Code >= $10000 then
    begin
      Dec(Code, $10000);
      FChars[N] := Char($D800 + (Code shr 10));
      FChars[N + 1] := Char($DC00 + (Code and $3FF));
      Inc(N, 2);
    end
    else
    begin
      FChars[N] := Char(Code);
      Inc(N);
    end;
  end;
  DropRaw(I);
  FCharLen := N;
end;

procedure TJsonStreamElementSequence.DecodeUtf16(AtEof: Boolean);
var
  I, N: Integer;
begin
  I := 0;
  N := 0;
  while I + 1 < FRawLen do
  begin
    if FBigEndian then
      FChars[N] := Char((FRaw[I] shl 8) or FRaw[I + 1])
    else
      FChars[N] := Char((FRaw[I + 1] shl 8) or FRaw[I]);
    Inc(N);
    Inc(I, 2);
  end;
  if AtEof and (I < FRawLen) then
  begin
    FChars[N] := #$FFFD;
    Inc(N);
    I := FRawLen;
  end;
  DropRaw(I);
  FCharLen := N;
end;

function TJsonStreamElementSequence.FillChars: Boolean;
begin
  FCharPos := 0;
  FCharLen := 0;
  if not FEncodingKnown then DetectEncoding;
  while FCharLen = 0 do
  begin
    if not FEof then ReadRaw;
    if FUtf16 then DecodeUtf16(FEof) else DecodeUtf8(FEof);
    if FEof and (FCharLen = 0) then Break;
  end;
  Result := FCharLen > 0;
end;

procedure TJsonStreamElementSequence.CountLine(C: Char);
begin
  if C = #10 then
  begin
    if FPrevCR then
      FPrevCR := False
    else
      Inc(FLine);
  end
  else
  begin
    Inc(FLine);
    FPrevCR := True;
  end;
end;

function TJsonStreamElementSequence.NextChar(out C: Char): Boolean;
begin
  if FCharPos >= FCharLen then
    if not FillChars then Exit(False);
  C := FChars[FCharPos];
  Inc(FCharPos);
  if (C = #10) or (C = #13) then
    CountLine(C)
  else
    FPrevCR := False;
  Result := True;
end;

function TJsonStreamElementSequence.PeekChar(out C: Char): Boolean;
begin
  if FCharPos >= FCharLen then
    if not FillChars then Exit(False);
  C := FChars[FCharPos];
  Result := True;
end;

procedure TJsonStreamElementSequence.Fail(const Msg: string);
begin
  FDone := True;
  raise EJsonSequenceError.CreateFmt('%s (near line %d)', [Msg, FLine]);
end;

procedure TJsonStreamElementSequence.AppendRun(P: PChar; Count: Integer);
var
  NewLen, NewCap: Integer;
begin
  if Count <= 0 then Exit;
  NewLen := FTextLen + Count;
  if (FMaxElementLength > 0) and (NewLen > FMaxElementLength) then
    Fail(Format('Element %d is larger than MaxElementLength (%d characters)', [FIndex, FMaxElementLength]));
  if NewLen > Length(FText) then
  begin
    NewCap := Length(FText) * 2;
    if NewCap < NewLen then NewCap := NewLen;
    if NewCap < 256 then NewCap := 256;
    SetLength(FText, NewCap);
  end;
  Move(P^, (PChar(FText) + FTextLen)^, Count * SizeOf(Char));
  FTextLen := NewLen;
end;

procedure TJsonStreamElementSequence.AppendChar(C: Char);
begin
  AppendRun(@C, 1);
end;

function TJsonStreamElementSequence.IsSpace(C: Char): Boolean;
begin
  case C of
    #9, #10, #13, ' ': Result := True;
    #11, #12, #$A0, #$FEFF, #$1680, #$2000..#$200A, #$2028, #$2029, #$202F, #$205F, #$3000:
      Result := FJson5;
  else
    Result := False;
  end;
end;

procedure TJsonStreamElementSequence.SkipComment;
var
  C, Prev: Char;
begin
  if not NextChar(C) then Fail('Invalid comment');
  if C = '/' then
  begin
    while NextChar(C) do
      if (C = #10) or (C = #13) then Exit;
    Exit;
  end;
  if C <> '*' then Fail('Invalid comment');
  Prev := #0;
  while NextChar(C) do
  begin
    if (Prev = '*') and (C = '/') then Exit;
    Prev := C;
  end;
  Fail('Unterminated comment');
end;

function TJsonStreamElementSequence.SkipToToken(out C: Char): Boolean;
begin
  while NextChar(C) do
  begin
    if IsSpace(C) then Continue;
    if C = '/' then
    begin
      SkipComment;
      Continue;
    end;
    Exit(True);
  end;
  Result := False;
end;

procedure TJsonStreamElementSequence.CollectString(Quote: Char);
var
  P, E, S: PChar;
  C: Char;
begin
  while True do
  begin
    if FCharPos >= FCharLen then
      if not FillChars then Break;
    P := @FChars[FCharPos];
    E := P + (FCharLen - FCharPos);
    S := P;
    while P < E do
    begin
      C := P^;
      if (C = Quote) or (C = '\') or (C < ' ') then Break;
      Inc(P);
    end;
    if P > S then
    begin
      AppendRun(S, Integer(P - S));
      Inc(FCharPos, Integer(P - S));
      FPrevCR := False;
    end;
    if P >= E then Continue;
    C := P^;
    Inc(FCharPos);
    AppendChar(C);
    if C = Quote then Exit;
    if C = '\' then
    begin
      if not NextChar(C) then Break;
      AppendChar(C);
    end
    else if (C = #10) or (C = #13) then
      CountLine(C)
    else
      FPrevCR := False;
  end;
  Fail(Format('Unterminated string in element %d', [FIndex]));
end;

procedure TJsonStreamElementSequence.CollectComment;
var
  C, Prev: Char;
begin
  if not PeekChar(C) then Fail(Format('Unterminated comment in element %d', [FIndex]));
  if (C <> '/') and (C <> '*') then Exit;
  NextChar(C);
  AppendChar(C);
  if C = '/' then
  begin
    while NextChar(C) do
    begin
      AppendChar(C);
      if (C = #10) or (C = #13) then Exit;
    end;
    Exit;
  end;
  Prev := #0;
  while NextChar(C) do
  begin
    AppendChar(C);
    if (Prev = '*') and (C = '/') then Exit;
    Prev := C;
  end;
  Fail(Format('Unterminated comment in element %d', [FIndex]));
end;

procedure TJsonStreamElementSequence.CollectScalar;
var
  P, E, S: PChar;
  C: Char;
begin
  while True do
  begin
    if FCharPos >= FCharLen then
      if not FillChars then Exit;
    P := @FChars[FCharPos];
    E := P + (FCharLen - FCharPos);
    S := P;
    while P < E do
    begin
      C := P^;
      if IsSpace(C) or (C = ',') or (C = ']') or (C = '/') then Break;
      Inc(P);
    end;
    if P > S then
    begin
      AppendRun(S, Integer(P - S));
      Inc(FCharPos, Integer(P - S));
      FPrevCR := False;
    end;
    if P < E then Exit;
  end;
end;

procedure TJsonStreamElementSequence.CollectContainer;
var
  P, E, S: PChar;
  C: Char;
  Depth: Integer;
begin
  Depth := 1;
  while Depth > 0 do
  begin
    if FCharPos >= FCharLen then
      if not FillChars then Fail(Format('Unterminated element %d', [FIndex]));
    P := @FChars[FCharPos];
    E := P + (FCharLen - FCharPos);
    S := P;
    while P < E do
    begin
      C := P^;
      if (Ord(C) < 128) and FStop[Ord(C)] then Break;
      Inc(P);
    end;
    if P > S then
    begin
      AppendRun(S, Integer(P - S));
      Inc(FCharPos, Integer(P - S));
      FPrevCR := False;
    end;
    if P >= E then Continue;
    C := P^;
    Inc(FCharPos);
    AppendChar(C);
    case C of
      '{', '[': Inc(Depth);
      '}', ']': Dec(Depth);
      '"': CollectString('"');
      '''': CollectString('''');
      '/': CollectComment;
      #10, #13: CountLine(C);
    end;
  end;
end;

procedure TJsonStreamElementSequence.CollectElement(First: Char);
begin
  FTextLen := 0;
  if Length(FText) > 1048576 then FText := '';
  AppendChar(First);
  case First of
    '"': CollectString('"');
    '''':
      if FJson5 then
        CollectString('''')
      else
        CollectScalar;
    '{', '[': CollectContainer;
  else
    CollectScalar;
  end;
end;

function TJsonStreamElementSequence.ParseElement: TJsonValue;
var
  Reader: TJsonReader;
  Text: string;
begin
  Result := nil;
  SetString(Text, PChar(FText), FTextLen);
  Reader := TJsonReader.Create(Text);
  try
    Reader.Json5 := FJson5;
    try
      if not Reader.Read then raise EJsonSequenceError.Create('Empty element');
      Result := DomFromReader(Reader);
      if Reader.Read then raise EJsonSequenceError.Create('Unexpected content after the element');
    except
      on E: Exception do
      begin
        FreeAndNil(Result);
        FDone := True;
        raise EJsonSequenceError.CreateFmt('Element %d, starting at line %d: %s',
          [FIndex, FElementLine, E.Message]);
      end;
    end;
  finally
    Reader.Free;
  end;
end;

procedure TJsonStreamElementSequence.Start;
var
  C: Char;
begin
  FStarted := True;
  if not SkipToToken(C) then
  begin
    FDone := True;
    raise EJsonSequenceError.Create('Empty JSON input');
  end;
  if C <> '[' then
  begin
    FDone := True;
    raise EJsonSequenceError.Create(
      'The sequence reader expects a JSON array at the top level. ' +
      'Use JsonConvert.DeserializeObject for anything else.');
  end;
end;

function TJsonStreamElementSequence.NextItem(out Element: TJsonValue): Boolean;
var
  C: Char;
begin
  Element := nil;
  if FDone then Exit(False);
  if not FStarted then Start;
  if not SkipToToken(C) then Fail('Unterminated array');
  if FNeedSeparator then
  begin
    if C = ']' then
    begin
      FDone := True;
      Exit(False);
    end;
    if C <> ',' then Fail(Format('Expected "," or "]" after element %d', [FIndex - 1]));
    if not SkipToToken(C) then Fail('Unterminated array');
    if C = ']' then
    begin
      if not FJson5 then Fail('Trailing comma before "]"');
      FDone := True;
      Exit(False);
    end;
  end
  else if C = ']' then
  begin
    FDone := True;
    Exit(False);
  end;
  if C = ',' then Fail('Unexpected ","');
  FElementLine := FLine;
  CollectElement(C);
  Element := ParseElement;
  FNeedSeparator := True;
  Inc(FIndex);
  Result := True;
end;

end.
