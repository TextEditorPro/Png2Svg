unit Png2Svg.Optimizer;

interface

type
  TSVGOptimizerOptions = record
    ApplyTransforms: Boolean;
    CleanupAttributeValues: Boolean;
    CollapseGroups: Boolean;
    ConvertPathData: Boolean;
    FloatPrecision: Integer;
    Indent: string;
    MinifyColors: Boolean;
    Pretty: Boolean;
    RemoveComments: Boolean;
    RemoveMetadata: Boolean;
    RemoveProlog: Boolean;
    RemoveUselessClose: Boolean;
    RemoveWhitespace: Boolean;
    class function Default: TSVGOptimizerOptions; static;
  end;

function OptimizeSVG(const ASource: string; const AOptions: TSVGOptimizerOptions): string;

implementation

uses
  System.Generics.Collections, System.Math, System.SysUtils;

type
  TSVGPathSegment = record
    Command: Char;
    X: Double;
    Y: Double;
    X1: Double;
    Y1: Double;
    X2: Double;
    Y2: Double;
    RadiusX: Double;
    RadiusY: Double;
    Rotation: Double;
    LargeArc: Boolean;
    Sweep: Boolean;
  end;

  TSVGPathSegments = TArray<TSVGPathSegment>;

  TSVGMatrix = record
    A: Double;
    B: Double;
    C: Double;
    D: Double;
    E: Double;
    F: Double;
    class function Identity: TSVGMatrix; static;
    function IsIdentity: Boolean;
    function Multiply(const AMatrix: TSVGMatrix): TSVGMatrix;
  end;

  TSVGNodeType = (ntDocument, ntElement, ntText, ntComment, ntCData, ntProcessingInstruction, ntDocType);

  TSVGAttribute = record
    Name: string;
    Value: string;
  end;

  TSVGNode = class(TObject)
  strict private
    FAttributes: TList<TSVGAttribute>;
    FChildren: TObjectList<TSVGNode>;
    FName: string;
    FNodeType: TSVGNodeType;
    FParent: TSVGNode;
    FText: string;
  public
    constructor Create(const ANodeType: TSVGNodeType);
    destructor Destroy; override;
    function AttributeIndex(const AName: string): Integer;
    function GetAttribute(const AName: string; const ADefault: string = ''): string;
    function HasAttribute(const AName: string): Boolean;
    function IsElement(const AName: string): Boolean;
    procedure RemoveAttribute(const AName: string);
    procedure SetAttribute(const AName: string; const AValue: string);
    property Attributes: TList<TSVGAttribute> read FAttributes;
    property Children: TObjectList<TSVGNode> read FChildren;
    property Name: string read FName write FName;
    property NodeType: TSVGNodeType read FNodeType;
    property Parent: TSVGNode read FParent write FParent;
    property Text: string read FText write FText;
  end;

  TSVGPathTokenizer = record
    Position: Integer;
    Text: string;
    function PeekCommand: Char;
    function ReadFlag(out AValue: Boolean): Boolean;
    function ReadNumber(out AValue: Double): Boolean;
    function SkipSeparators: Boolean;
  end;

  TSVGPathWriter = record
    LastCommand: Char;
    LastNumberHadDot: Boolean;
    Precision: Integer;
    Resolution: Double;
    StringBuilder: TStringBuilder;
    function FormatNumber(const AValue: Double): string;
    function MeasureLength(const ACommand: Char; const AValues: array of Double): Integer;
    function RoundValue(const AValue: Double): Double;
    procedure WriteCommand(const ACommand: Char);
    procedure WriteNumber(const AValue: Double);
  end;

const
  EPSILON = 1E-9;

var
  GInvariantFormatSettings: TFormatSettings;

{ TSVGOptimizerOptions }

class function TSVGOptimizerOptions.Default: TSVGOptimizerOptions;
begin
  Result.ApplyTransforms := True;
  Result.CleanupAttributeValues := True;
  Result.CollapseGroups := True;
  Result.ConvertPathData := True;
  Result.FloatPrecision := 3;
  Result.Indent := '  ';
  Result.MinifyColors := True;
  Result.Pretty := False;
  Result.RemoveComments := True;
  Result.RemoveMetadata := True;
  Result.RemoveProlog := True;
  Result.RemoveUselessClose := True;
  Result.RemoveWhitespace := True;
end;

{ TSVGMatrix }

class function TSVGMatrix.Identity: TSVGMatrix;
begin
  Result.A := 1;
  Result.B := 0;
  Result.C := 0;
  Result.D := 1;
  Result.E := 0;
  Result.F := 0;
end;

function TSVGMatrix.IsIdentity: Boolean;
begin
  Result := SameValue(A, 1, EPSILON) and SameValue(B, 0, EPSILON) and SameValue(C, 0, EPSILON) and SameValue(D, 1, EPSILON) and
    SameValue(E, 0, EPSILON) and SameValue(F, 0, EPSILON);
end;

function TSVGMatrix.Multiply(const AMatrix: TSVGMatrix): TSVGMatrix;
begin
  Result.A := A * AMatrix.A + C * AMatrix.B;
  Result.B := B * AMatrix.A + D * AMatrix.B;
  Result.C := A * AMatrix.C + C * AMatrix.D;
  Result.D := B * AMatrix.C + D * AMatrix.D;
  Result.E := A * AMatrix.E + C * AMatrix.F + E;
  Result.F := B * AMatrix.E + D * AMatrix.F + F;
end;

{ TSVGNode }

constructor TSVGNode.Create(const ANodeType: TSVGNodeType);
begin
  inherited Create;

  FNodeType := ANodeType;
  FAttributes := TList<TSVGAttribute>.Create;
  FChildren := TObjectList<TSVGNode>.Create(True);
end;

destructor TSVGNode.Destroy;
begin
  FChildren.Free;
  FAttributes.Free;

  inherited Destroy;
end;

function TSVGNode.AttributeIndex(const AName: string): Integer;
var
  LIndex: Integer;
begin
  for LIndex := 0 to FAttributes.Count - 1 do
  if FAttributes[LIndex].Name = AName then
    Exit(LIndex);

  Result := -1;
end;

function TSVGNode.GetAttribute(const AName: string; const ADefault: string = ''): string;
var
  LIndex: Integer;
begin
  LIndex := AttributeIndex(AName);

  if LIndex >= 0 then
    Result := FAttributes[LIndex].Value
  else
    Result := ADefault;
end;

function TSVGNode.HasAttribute(const AName: string): Boolean;
begin
  Result := AttributeIndex(AName) >= 0;
end;

function TSVGNode.IsElement(const AName: string): Boolean;
begin
  Result := (FNodeType = ntElement) and (FName = AName);
end;

procedure TSVGNode.RemoveAttribute(const AName: string);
var
  LIndex: Integer;
begin
  LIndex := AttributeIndex(AName);

  if LIndex >= 0 then
    FAttributes.Delete(LIndex);
end;

procedure TSVGNode.SetAttribute(const AName: string; const AValue: string);
var
  LAttribute: TSVGAttribute;
  LIndex: Integer;
begin
  LAttribute.Name := AName;
  LAttribute.Value := AValue;
  LIndex := AttributeIndex(AName);

  if LIndex >= 0 then
    FAttributes[LIndex] := LAttribute
  else
    FAttributes.Add(LAttribute);
end;

{ TSVGPathTokenizer }

function TSVGPathTokenizer.PeekCommand: Char;
begin
  if SkipSeparators and CharInSet(Text[Position], ['a'..'z', 'A'..'Z']) then
    Result := Text[Position]
  else
    Result := #0;
end;

function TSVGPathTokenizer.ReadFlag(out AValue: Boolean): Boolean;
begin
  Result := SkipSeparators and CharInSet(Text[Position], ['0', '1']);

  if Result then
  begin
    AValue := Text[Position] = '1';
    Inc(Position);
  end
  else
    AValue := False;
end;

function TSVGPathTokenizer.ReadNumber(out AValue: Double): Boolean;
var
  LHasDot, LHasExponent: Boolean;
  LStartPosition: Integer;
begin
  AValue := 0;

  if not SkipSeparators then
    Exit(False);

  LStartPosition := Position;
  LHasDot := False;
  LHasExponent := False;

  if CharInSet(Text[Position], ['+', '-']) then
    Inc(Position);

  while Position <= Length(Text) do
  begin
    case Text[Position] of
      '0'..'9': ;
      '.':
        if LHasDot or LHasExponent then
          Break
        else
          LHasDot := True;
      'e', 'E':
        begin
          if LHasExponent then
            Break;

          LHasExponent := True;

          if (Position < Length(Text)) and CharInSet(Text[Position + 1], ['+', '-']) then
            Inc(Position);
        end;
    else
      Break;
    end;

    Inc(Position);
  end;

  if Position = LStartPosition then
    Exit(False);

  Result := TryStrToFloat(Copy(Text, LStartPosition, Position - LStartPosition), AValue, GInvariantFormatSettings);

  if not Result then
    Position := LStartPosition;
end;

function TSVGPathTokenizer.SkipSeparators: Boolean;
begin
  while (Position <= Length(Text)) and CharInSet(Text[Position], [' ', #9, #10, #13, ',']) do
    Inc(Position);

  Result := Position <= Length(Text);
end;

{ TSVGPathWriter }

function TSVGPathWriter.FormatNumber(const AValue: Double): string;
var
  LNegative: Boolean;
begin
  Result := FloatToStrF(AValue, ffFixed, 18, Precision, GInvariantFormatSettings);

  if Pos('.', Result) > 0 then
  begin
    while Result[Length(Result)] = '0' do
      SetLength(Result, Length(Result) - 1);

    if Result[Length(Result)] = '.' then
      SetLength(Result, Length(Result) - 1);
  end;

  LNegative := (Result <> '') and (Result[1] = '-');

  if LNegative then
    Delete(Result, 1, 1);

  if (Length(Result) > 1) and (Result[1] = '0') and (Result[2] = '.') then
    Delete(Result, 1, 1);

  if (Result = '') or (Result = '0') then
  begin
    Result := '0';
    LNegative := False;
  end;

  if LNegative then
    Result := '-' + Result;
end;

function TSVGPathWriter.MeasureLength(const ACommand: Char; const AValues: array of Double): Integer;
var
  LHadDot, LNeedLetter: Boolean;
  LIndex: Integer;
  LNumber: string;
begin
  LNeedLetter := CharInSet(ACommand, ['M', 'm']) or ((ACommand <> LastCommand) and
    not (((ACommand = 'L') and (LastCommand = 'M')) or ((ACommand = 'l') and (LastCommand = 'm'))));
  Result := Ord(LNeedLetter);
  LHadDot := LastNumberHadDot;

  for LIndex := 0 to High(AValues) do
  begin
    LNumber := FormatNumber(AValues[LIndex]);

    if ((LIndex > 0) or not LNeedLetter) and not ((LNumber[1] = '-') or ((LNumber[1] = '.') and LHadDot)) then
      Inc(Result);

    Inc(Result, Length(LNumber));
    LHadDot := Pos('.', LNumber) > 0;
  end;
end;

function TSVGPathWriter.RoundValue(const AValue: Double): Double;
var
  LRounded: Double;
begin
  Result := RoundTo(AValue, TRoundToEXRangeExtended(-Precision));

  if Precision > 0 then
  begin
    LRounded := RoundTo(AValue, TRoundToEXRangeExtended(1 - Precision));

    if Abs(LRounded - AValue) < Resolution - EPSILON then
      Result := LRounded;
  end;

  { Negative zero compares equal to zero; the assignment makes it positive so that no "-0" is written }
  if Result = 0 then
    Result := 0;
end;

procedure TSVGPathWriter.WriteCommand(const ACommand: Char);
begin
  if (ACommand = LastCommand) and not CharInSet(ACommand, ['M', 'm']) then
    Exit;

  if ((ACommand = 'L') and (LastCommand = 'M')) or ((ACommand = 'l') and (LastCommand = 'm')) then
  begin
    LastCommand := ACommand;
    Exit;
  end;

  StringBuilder.Append(ACommand);
  LastCommand := ACommand;
  LastNumberHadDot := False;
end;

procedure TSVGPathWriter.WriteNumber(const AValue: Double);
var
  LNumber: string;
  LPreviousChar: Char;
begin
  LNumber := FormatNumber(AValue);

  if StringBuilder.Length > 0 then
  begin
    LPreviousChar := StringBuilder.Chars[StringBuilder.Length - 1];

    if not CharInSet(LPreviousChar, ['a'..'z', 'A'..'Z']) and
      not ((LNumber[1] = '-') or ((LNumber[1] = '.') and LastNumberHadDot)) then
      StringBuilder.Append(' ');
  end;

  StringBuilder.Append(LNumber);
  LastNumberHadDot := Pos('.', LNumber) > 0;
end;

{ XML }

function DecodeEntities(const AText: string): string;
var
  LCode: Integer;
  LEndIndex, LIndex: Integer;
  LEntity: string;
  LStringBuilder: TStringBuilder;
begin
  if Pos('&', AText) = 0 then
    Exit(AText);

  LStringBuilder := TStringBuilder.Create(Length(AText));
  try
    LIndex := 1;

    while LIndex <= Length(AText) do
    begin
      if AText[LIndex] = '&' then
      begin
        LEndIndex := LIndex + 1;

        while (LEndIndex <= Length(AText)) and (LEndIndex - LIndex <= 10) and (AText[LEndIndex] <> ';') do
          Inc(LEndIndex);

        if (LEndIndex <= Length(AText)) and (AText[LEndIndex] = ';') then
        begin
          LEntity := Copy(AText, LIndex + 1, LEndIndex - LIndex - 1);

          if LEntity = 'amp' then
            LStringBuilder.Append('&')
          else
          if LEntity = 'lt' then
            LStringBuilder.Append('<')
          else
          if LEntity = 'gt' then
            LStringBuilder.Append('>')
          else
          if LEntity = 'quot' then
            LStringBuilder.Append('"')
          else
          if LEntity = 'apos' then
            LStringBuilder.Append('''')
          else
          if (LEntity <> '') and (LEntity[1] = '#') then
          begin
            if (Length(LEntity) > 1) and ((LEntity[2] = 'x') or (LEntity[2] = 'X')) then
              LCode := StrToIntDef('$' + Copy(LEntity, 3, MaxInt), -1)
            else
              LCode := StrToIntDef(Copy(LEntity, 2, MaxInt), -1);

            if LCode >= 0 then
              LStringBuilder.Append(Char(LCode))
            else
              LStringBuilder.Append(Copy(AText, LIndex, LEndIndex - LIndex + 1));
          end
          else
            LStringBuilder.Append(Copy(AText, LIndex, LEndIndex - LIndex + 1));

          LIndex := LEndIndex + 1;
          Continue;
        end;
      end;

      LStringBuilder.Append(AText[LIndex]);
      Inc(LIndex);
    end;

    Result := LStringBuilder.ToString;
  finally
    LStringBuilder.Free;
  end;
end;

function IsEntityStart(const AText: string; const AIndex: Integer): Boolean;
var
  LIndex: Integer;
begin
  LIndex := AIndex + 1;

  if (LIndex <= Length(AText)) and (AText[LIndex] = '#') then
    Inc(LIndex);

  if (LIndex > Length(AText)) or not CharInSet(AText[LIndex], ['a'..'z', 'A'..'Z', '0'..'9']) then
    Exit(False);

  while (LIndex <= Length(AText)) and CharInSet(AText[LIndex], ['a'..'z', 'A'..'Z', '0'..'9']) do
    Inc(LIndex);

  Result := (LIndex <= Length(AText)) and (AText[LIndex] = ';');
end;

function EncodeText(const AText: string; const AForAttribute: Boolean): string;
var
  LIndex: Integer;
  LStringBuilder: TStringBuilder;
begin
  LStringBuilder := TStringBuilder.Create(Length(AText) + 8);
  try
    for LIndex := 1 to Length(AText) do
      case AText[LIndex] of
        '&':
          if IsEntityStart(AText, LIndex) then
            LStringBuilder.Append('&')
          else
            LStringBuilder.Append('&amp;');
        '<':
          LStringBuilder.Append('&lt;');
        '>':
          if AForAttribute then
            LStringBuilder.Append('>')
          else
            LStringBuilder.Append('&gt;');
        '"':
          if AForAttribute then
            LStringBuilder.Append('&quot;')
          else
            LStringBuilder.Append('"');
      else
        LStringBuilder.Append(AText[LIndex]);
      end;

    Result := LStringBuilder.ToString;
  finally
    LStringBuilder.Free;
  end;
end;

function IsNameChar(const AChar: Char): Boolean;
begin
  Result := CharInSet(AChar, ['a'..'z', 'A'..'Z', '0'..'9', '_', ':', '-', '.']) or (Ord(AChar) > 127);
end;

function ParseSVGXML(const ASource: string): TSVGNode;
var
  LCurrentNode: TSVGNode;
  LEndName: string;
  LLength: Integer;
  LNode: TSVGNode;
  LPosition: Integer;
  LStartPosition: Integer;

  function ReadName: string;
  var
    LNamePosition: Integer;
  begin
    LNamePosition := LPosition;

    while (LPosition <= LLength) and IsNameChar(ASource[LPosition]) do
      Inc(LPosition);

    Result := Copy(ASource, LNamePosition, LPosition - LNamePosition);
  end;

  function ReadUntil(const ATerminator: string): string;
  var
    LTerminatorPosition: Integer;
  begin
    LTerminatorPosition := Pos(ATerminator, ASource, LPosition);

    if LTerminatorPosition = 0 then
      LTerminatorPosition := LLength + 1;

    Result := Copy(ASource, LPosition, LTerminatorPosition - LPosition);

    LPosition := LTerminatorPosition + Length(ATerminator);
  end;

  procedure AddNode(const ANode: TSVGNode);
  begin
    ANode.Parent := LCurrentNode;
    LCurrentNode.Children.Add(ANode);
  end;

  procedure SkipWhitespace;
  begin
    while (LPosition <= LLength) and CharInSet(ASource[LPosition], [' ', #9, #10, #13]) do
      Inc(LPosition);
  end;

  procedure ParseDocType;
  var
    LDepth: Integer;
    LDocTypeNode: TSVGNode;
    LDocTypePosition: Integer;
  begin
    LDocTypePosition := LPosition;
    LDepth := 0;

    while LPosition <= LLength do
    begin
      case ASource[LPosition] of
        '[': Inc(LDepth);
        ']': Dec(LDepth);
        '>':
          if LDepth <= 0 then
            Break;
      end;

      Inc(LPosition);
    end;

    LDocTypeNode := TSVGNode.Create(ntDocType);
    LDocTypeNode.Text := Copy(ASource, LDocTypePosition, LPosition - LDocTypePosition);
    Inc(LPosition);
    AddNode(LDocTypeNode);
  end;

  procedure ParseElement;
  var
    LAttribute: TSVGAttribute;
    LElementNode: TSVGNode;
    LQuote: Char;
    LValuePosition: Integer;
  begin
    LElementNode := TSVGNode.Create(ntElement);
    LElementNode.Name := ReadName;
    AddNode(LElementNode);

    while True do
    begin
      SkipWhitespace;

      if LPosition > LLength then
        Exit;

      if ASource[LPosition] = '>' then
      begin
        Inc(LPosition);
        LCurrentNode := LElementNode;
        Exit;
      end;

      if (ASource[LPosition] = '/') and (LPosition < LLength) and (ASource[LPosition + 1] = '>') then
      begin
        Inc(LPosition, 2);
        Exit;
      end;

      LAttribute.Name := ReadName;

      if LAttribute.Name = '' then
      begin
        Inc(LPosition);
        Continue;
      end;

      SkipWhitespace;
      LAttribute.Value := '';

      if (LPosition <= LLength) and (ASource[LPosition] = '=') then
      begin
        Inc(LPosition);
        SkipWhitespace;

        if (LPosition <= LLength) and CharInSet(ASource[LPosition], ['"', '''']) then
        begin
          LQuote := ASource[LPosition];
          Inc(LPosition);
          LValuePosition := LPosition;

          while (LPosition <= LLength) and (ASource[LPosition] <> LQuote) do
            Inc(LPosition);

          LAttribute.Value := DecodeEntities(Copy(ASource, LValuePosition, LPosition - LValuePosition));
          Inc(LPosition);
        end
        else
        begin
          LValuePosition := LPosition;

          while (LPosition <= LLength) and not CharInSet(ASource[LPosition], [' ', #9, #10, #13, '>', '/']) do
            Inc(LPosition);

          LAttribute.Value := DecodeEntities(Copy(ASource, LValuePosition, LPosition - LValuePosition));
        end;
      end;

      LElementNode.Attributes.Add(LAttribute);
    end;
  end;

begin
  Result := TSVGNode.Create(ntDocument);

  LCurrentNode := Result;
  LPosition := 1;
  LLength := Length(ASource);

  if (LLength > 0) and (ASource[1] = #$FEFF) then
    Inc(LPosition);

  while LPosition <= LLength do
  begin
    if ASource[LPosition] = '<' then
    begin
      if Copy(ASource, LPosition, 4) = '<!--' then
      begin
        Inc(LPosition, 4);
        LNode := TSVGNode.Create(ntComment);
        LNode.Text := ReadUntil('-->');
        AddNode(LNode);
      end
      else
      if Copy(ASource, LPosition, 9) = '<![CDATA[' then
      begin
        Inc(LPosition, 9);
        LNode := TSVGNode.Create(ntCData);
        LNode.Text := ReadUntil(']]>');
        AddNode(LNode);
      end
      else
      if Copy(ASource, LPosition, 2) = '<?' then
      begin
        Inc(LPosition, 2);
        LNode := TSVGNode.Create(ntProcessingInstruction);
        LNode.Text := ReadUntil('?>');
        AddNode(LNode);
      end
      else
      if UpperCase(Copy(ASource, LPosition, 9)) = '<!DOCTYPE' then
      begin
        Inc(LPosition, 2);
        ParseDocType;
      end
      else
      if Copy(ASource, LPosition, 2) = '</' then
      begin
        Inc(LPosition, 2);
        LEndName := ReadName;
        ReadUntil('>');
        LNode := LCurrentNode;

        while Assigned(LNode) and (LNode.NodeType = ntElement) and (LNode.Name <> LEndName) do
          LNode := LNode.Parent;

        if Assigned(LNode) and (LNode.NodeType = ntElement) then
          LCurrentNode := LNode.Parent;
      end
      else
      if (LPosition < LLength) and IsNameChar(ASource[LPosition + 1]) then
      begin
        Inc(LPosition);
        ParseElement;
      end
      else
      begin
        LNode := TSVGNode.Create(ntText);
        LNode.Text := '<';
        AddNode(LNode);
        Inc(LPosition);
      end;
    end
    else
    begin
      LStartPosition := LPosition;

      while (LPosition <= LLength) and (ASource[LPosition] <> '<') do
        Inc(LPosition);

      LNode := TSVGNode.Create(ntText);
      LNode.Text := DecodeEntities(Copy(ASource, LStartPosition, LPosition - LStartPosition));

      AddNode(LNode);
    end;
  end;
end;

function SerializeSVGXML(const ARoot: TSVGNode; const APretty: Boolean; const AIndent: string): string;
var
  LStringBuilder: TStringBuilder;

  function HasTextContent(const ANode: TSVGNode): Boolean;
  var
    LChild: TSVGNode;
  begin
    for LChild in ANode.Children do
    if LChild.NodeType in [ntText, ntCData] then
      Exit(True);

    Result := False;
  end;

  procedure AppendIndent(const ALevel: Integer);
  var
    LIndex: Integer;
  begin
    for LIndex := 1 to ALevel do
      LStringBuilder.Append(AIndent);
  end;

  procedure EmitNode(const ANode: TSVGNode; const ALevel: Integer; const AInlineMode: Boolean);
  var
    LAttribute: TSVGAttribute;
    LChild: TSVGNode;
    LNewLine: Boolean;
  begin
    LNewLine := APretty and not AInlineMode;

    case ANode.NodeType of
      ntDocument:
        for LChild in ANode.Children do
          EmitNode(LChild, ALevel, False);
      ntElement:
        begin
          if LNewLine and (LStringBuilder.Length > 0) then
            LStringBuilder.AppendLine;

          if LNewLine then
            AppendIndent(ALevel);

          LStringBuilder.Append('<').Append(ANode.Name);

          for LAttribute in ANode.Attributes do
            LStringBuilder.Append(' ').Append(LAttribute.Name).Append('="').Append(EncodeText(LAttribute.Value, True)).Append('"');

          if ANode.Children.Count = 0 then
            LStringBuilder.Append('/>')
          else
          begin
            LStringBuilder.Append('>');

            if HasTextContent(ANode) then
            begin
              for LChild in ANode.Children do
                EmitNode(LChild, ALevel + 1, True);
            end
            else
            begin
              for LChild in ANode.Children do
                EmitNode(LChild, ALevel + 1, AInlineMode);

              if LNewLine then
              begin
                LStringBuilder.AppendLine;
                AppendIndent(ALevel);
              end;
            end;

            LStringBuilder.Append('</').Append(ANode.Name).Append('>');
          end;
        end;
      ntText:
        LStringBuilder.Append(EncodeText(ANode.Text, False));
      ntComment:
        begin
          if LNewLine and (LStringBuilder.Length > 0) then
            LStringBuilder.AppendLine;

          LStringBuilder.Append('<!--').Append(ANode.Text).Append('-->');
        end;
      ntCData:
        LStringBuilder.Append('<![CDATA[').Append(ANode.Text).Append(']]>');
      ntProcessingInstruction:
        begin
          if LNewLine and (LStringBuilder.Length > 0) then
            LStringBuilder.AppendLine;

          LStringBuilder.Append('<?').Append(ANode.Text).Append('?>');
        end;
      ntDocType:
        begin
          if LNewLine and (LStringBuilder.Length > 0) then
            LStringBuilder.AppendLine;

          LStringBuilder.Append('<!').Append(ANode.Text).Append('>');
        end;
    end;
  end;

begin
  LStringBuilder := TStringBuilder.Create;
  try
    EmitNode(ARoot, 0, False);
    Result := LStringBuilder.ToString;
  finally
    LStringBuilder.Free;
  end;
end;

{ Path data }

function ParseSVGPath(const APathData: string): TSVGPathSegments;
var
  LCommand, LPreviousCommand: Char;
  LCurrentX, LCurrentY: Double;
  LLastControlX, LLastControlY: Double;
  LRelative: Boolean;
  LSegment: TSVGPathSegment;
  LSegments: TList<TSVGPathSegment>;
  LStartX, LStartY: Double;
  LSuccess: Boolean;
  LTokenizer: TSVGPathTokenizer;
  LValues: array [0..6] of Double;

  function ReadValues(const ACount: Integer): Boolean;
  var
    LIndex: Integer;
  begin
    for LIndex := 0 to ACount - 1 do
    if not LTokenizer.ReadNumber(LValues[LIndex]) then
      Exit(False);

    Result := True;
  end;

  function ToAbsoluteX(const AX: Double): Double;
  begin
    if LRelative then
      Result := LCurrentX + AX
    else
      Result := AX;
  end;

  function ToAbsoluteY(const AY: Double): Double;
  begin
    if LRelative then
      Result := LCurrentY + AY
    else
      Result := AY;
  end;

  procedure AddSegment;
  begin
    LSegments.Add(LSegment);
    LCurrentX := LSegment.X;
    LCurrentY := LSegment.Y;
  end;

begin
  LSegments := TList<TSVGPathSegment>.Create;
  try
    LTokenizer.Text := APathData;
    LTokenizer.Position := 1;
    LCurrentX := 0;
    LCurrentY := 0;
    LStartX := 0;
    LStartY := 0;
    LLastControlX := 0;
    LLastControlY := 0;
    LPreviousCommand := #0;
    LCommand := #0;

    while LTokenizer.SkipSeparators do
    begin
      if CharInSet(LTokenizer.Text[LTokenizer.Position], ['a'..'z', 'A'..'Z']) then
      begin
        LCommand := LTokenizer.Text[LTokenizer.Position];
        Inc(LTokenizer.Position);
      end
      else
      begin
        if LCommand = #0 then
          Break;

        if LCommand = 'M' then
          LCommand := 'L'
        else
        if LCommand = 'm' then
          LCommand := 'l'
        else
        if CharInSet(LCommand, ['Z', 'z']) then
          Break;
      end;

      LRelative := CharInSet(LCommand, ['a'..'z']);
      FillChar(LSegment, SizeOf(LSegment), 0);
      LSuccess := True;

      case UpCase(LCommand) of
        'M':
          begin
            LSuccess := ReadValues(2);

            if LSuccess then
            begin
              LSegment.Command := 'M';
              LSegment.X := ToAbsoluteX(LValues[0]);
              LSegment.Y := ToAbsoluteY(LValues[1]);
              AddSegment;
              LStartX := LCurrentX;
              LStartY := LCurrentY;
            end;
          end;
        'L':
          begin
            LSuccess := ReadValues(2);

            if LSuccess then
            begin
              LSegment.Command := 'L';
              LSegment.X := ToAbsoluteX(LValues[0]);
              LSegment.Y := ToAbsoluteY(LValues[1]);
              AddSegment;
            end;
          end;
        'H':
          begin
            LSuccess := ReadValues(1);

            if LSuccess then
            begin
              LSegment.Command := 'L';
              LSegment.X := ToAbsoluteX(LValues[0]);
              LSegment.Y := LCurrentY;
              AddSegment;
            end;
          end;
        'V':
          begin
            LSuccess := ReadValues(1);

            if LSuccess then
            begin
              LSegment.Command := 'L';
              LSegment.X := LCurrentX;
              LSegment.Y := ToAbsoluteY(LValues[0]);
              AddSegment;
            end;
          end;
        'C':
          begin
            LSuccess := ReadValues(6);

            if LSuccess then
            begin
              LSegment.Command := 'C';
              LSegment.X1 := ToAbsoluteX(LValues[0]);
              LSegment.Y1 := ToAbsoluteY(LValues[1]);
              LSegment.X2 := ToAbsoluteX(LValues[2]);
              LSegment.Y2 := ToAbsoluteY(LValues[3]);
              LSegment.X := ToAbsoluteX(LValues[4]);
              LSegment.Y := ToAbsoluteY(LValues[5]);
              LLastControlX := LSegment.X2;
              LLastControlY := LSegment.Y2;
              AddSegment;
            end;
          end;
        'S':
          begin
            LSuccess := ReadValues(4);

            if LSuccess then
            begin
              LSegment.Command := 'C';

              if CharInSet(LPreviousCommand, ['C', 'c', 'S', 's']) then
              begin
                LSegment.X1 := 2 * LCurrentX - LLastControlX;
                LSegment.Y1 := 2 * LCurrentY - LLastControlY;
              end
              else
              begin
                LSegment.X1 := LCurrentX;
                LSegment.Y1 := LCurrentY;
              end;

              LSegment.X2 := ToAbsoluteX(LValues[0]);
              LSegment.Y2 := ToAbsoluteY(LValues[1]);
              LSegment.X := ToAbsoluteX(LValues[2]);
              LSegment.Y := ToAbsoluteY(LValues[3]);
              LLastControlX := LSegment.X2;
              LLastControlY := LSegment.Y2;
              AddSegment;
            end;
          end;
        'Q':
          begin
            LSuccess := ReadValues(4);

            if LSuccess then
            begin
              LSegment.Command := 'Q';
              LSegment.X1 := ToAbsoluteX(LValues[0]);
              LSegment.Y1 := ToAbsoluteY(LValues[1]);
              LSegment.X := ToAbsoluteX(LValues[2]);
              LSegment.Y := ToAbsoluteY(LValues[3]);
              LLastControlX := LSegment.X1;
              LLastControlY := LSegment.Y1;
              AddSegment;
            end;
          end;
        'T':
          begin
            LSuccess := ReadValues(2);

            if LSuccess then
            begin
              LSegment.Command := 'Q';

              if CharInSet(LPreviousCommand, ['Q', 'q', 'T', 't']) then
              begin
                LSegment.X1 := 2 * LCurrentX - LLastControlX;
                LSegment.Y1 := 2 * LCurrentY - LLastControlY;
              end
              else
              begin
                LSegment.X1 := LCurrentX;
                LSegment.Y1 := LCurrentY;
              end;

              LSegment.X := ToAbsoluteX(LValues[0]);
              LSegment.Y := ToAbsoluteY(LValues[1]);
              LLastControlX := LSegment.X1;
              LLastControlY := LSegment.Y1;
              AddSegment;
            end;
          end;
        'A':
          begin
            LSuccess := ReadValues(3) and LTokenizer.ReadFlag(LSegment.LargeArc) and LTokenizer.ReadFlag(LSegment.Sweep) and
              LTokenizer.ReadNumber(LValues[3]) and LTokenizer.ReadNumber(LValues[4]);

            if LSuccess then
            begin
              LSegment.Command := 'A';
              LSegment.RadiusX := Abs(LValues[0]);
              LSegment.RadiusY := Abs(LValues[1]);
              LSegment.Rotation := LValues[2];
              LSegment.X := ToAbsoluteX(LValues[3]);
              LSegment.Y := ToAbsoluteY(LValues[4]);
              AddSegment;
            end;
          end;
        'Z':
          begin
            LSegment.Command := 'Z';
            LSegment.X := LStartX;
            LSegment.Y := LStartY;
            AddSegment;
          end;
      else
        LSuccess := False;
      end;

      if not LSuccess then
        Break;

      LPreviousCommand := LCommand;
    end;

    Result := LSegments.ToArray;
  finally
    LSegments.Free;
  end;
end;

function ConvertArcToCubics(const AStartX, AStartY: Double; const ASegment: TSVGPathSegment): TSVGPathSegments;
var
  LAngleStep: Double;
  LCenterFactor: Double;
  LCenterPrimeX, LCenterPrimeY: Double;
  LCenterX, LCenterY: Double;
  LControlFactor: Double;
  LCosRotation, LSinRotation: Double;
  LCubics: TList<TSVGPathSegment>;
  LDerivative1X, LDerivative1Y, LDerivative2X, LDerivative2Y: Double;
  LIndex: Integer;
  LLambda: Double;
  LPoint1X, LPoint1Y, LPoint2X, LPoint2Y: Double;
  LPrimeX, LPrimeY: Double;
  LRadiusX, LRadiusY: Double;
  LRotation: Double;
  LSamePoint: Boolean;
  LSegment: TSVGPathSegment;
  LSegmentCount: Integer;
  LSegmentEndAngle, LSegmentStartAngle: Double;
  LSign: Double;
  LStartAngle, LSweepAngle: Double;

  function CalculateVectorAngle(const AFromX, AFromY, AToX, AToY: Double): Double;
  var
    LDotProduct, LLength: Double;
  begin
    LDotProduct := AFromX * AToX + AFromY * AToY;
    LLength := Sqrt(AFromX * AFromX + AFromY * AFromY) * Sqrt(AToX * AToX + AToY * AToY);

    if LLength = 0 then
      Exit(0);

    Result := ArcCos(EnsureRange(LDotProduct / LLength, -1, 1));

    if AFromX * AToY - AFromY * AToX < 0 then
      Result := -Result;
  end;

  procedure CalculatePoint(const AAngle: Double; out AX, AY, ADerivativeX, ADerivativeY: Double);
  var
    LCosAngle, LSinAngle: Double;
  begin
    LCosAngle := Cos(AAngle);
    LSinAngle := Sin(AAngle);
    AX := LCenterX + LRadiusX * LCosAngle * LCosRotation - LRadiusY * LSinAngle * LSinRotation;
    AY := LCenterY + LRadiusX * LCosAngle * LSinRotation + LRadiusY * LSinAngle * LCosRotation;
    ADerivativeX := -LRadiusX * LSinAngle * LCosRotation - LRadiusY * LCosAngle * LSinRotation;
    ADerivativeY := -LRadiusX * LSinAngle * LSinRotation + LRadiusY * LCosAngle * LCosRotation;
  end;

begin
  SetLength(Result, 0);
  LRadiusX := Abs(ASegment.RadiusX);
  LRadiusY := Abs(ASegment.RadiusY);
  LSamePoint := SameValue(AStartX, ASegment.X, EPSILON) and SameValue(AStartY, ASegment.Y, EPSILON);

  if (LRadiusX = 0) or (LRadiusY = 0) or LSamePoint then
  begin
    if not LSamePoint then
    begin
      SetLength(Result, 1);
      Result[0].Command := 'L';
      Result[0].X := ASegment.X;
      Result[0].Y := ASegment.Y;
    end;

    Exit;
  end;

  LRotation := DegToRad(ASegment.Rotation);
  LCosRotation := Cos(LRotation);
  LSinRotation := Sin(LRotation);
  LPrimeX := LCosRotation * (AStartX - ASegment.X) / 2 + LSinRotation * (AStartY - ASegment.Y) / 2;
  LPrimeY := -LSinRotation * (AStartX - ASegment.X) / 2 + LCosRotation * (AStartY - ASegment.Y) / 2;
  LLambda := Sqr(LPrimeX) / Sqr(LRadiusX) + Sqr(LPrimeY) / Sqr(LRadiusY);

  if LLambda > 1 then
  begin
    LRadiusX := LRadiusX * Sqrt(LLambda);
    LRadiusY := LRadiusY * Sqrt(LLambda);
  end;

  LCenterFactor := (Sqr(LRadiusX) * Sqr(LRadiusY) - Sqr(LRadiusX) * Sqr(LPrimeY) - Sqr(LRadiusY) * Sqr(LPrimeX)) /
    (Sqr(LRadiusX) * Sqr(LPrimeY) + Sqr(LRadiusY) * Sqr(LPrimeX));

  if LCenterFactor < 0 then
    LCenterFactor := 0;

  if ASegment.LargeArc = ASegment.Sweep then
    LSign := -1
  else
    LSign := 1;

  LCenterFactor := LSign * Sqrt(LCenterFactor);
  LCenterPrimeX := LCenterFactor * LRadiusX * LPrimeY / LRadiusY;
  LCenterPrimeY := -LCenterFactor * LRadiusY * LPrimeX / LRadiusX;
  LCenterX := LCosRotation * LCenterPrimeX - LSinRotation * LCenterPrimeY + (AStartX + ASegment.X) / 2;
  LCenterY := LSinRotation * LCenterPrimeX + LCosRotation * LCenterPrimeY + (AStartY + ASegment.Y) / 2;
  LStartAngle := CalculateVectorAngle(1, 0, (LPrimeX - LCenterPrimeX) / LRadiusX, (LPrimeY - LCenterPrimeY) / LRadiusY);
  LSweepAngle := CalculateVectorAngle((LPrimeX - LCenterPrimeX) / LRadiusX, (LPrimeY - LCenterPrimeY) / LRadiusY,
    (-LPrimeX - LCenterPrimeX) / LRadiusX, (-LPrimeY - LCenterPrimeY) / LRadiusY);

  if not ASegment.Sweep and (LSweepAngle > 0) then
    LSweepAngle := LSweepAngle - 2 * Pi
  else
  if ASegment.Sweep and (LSweepAngle < 0) then
    LSweepAngle := LSweepAngle + 2 * Pi;

  LSegmentCount := Max(1, Ceil(Abs(LSweepAngle) / (Pi / 2) - 1E-6));
  LAngleStep := LSweepAngle / LSegmentCount;
  LControlFactor := 4 / 3 * Tan(LAngleStep / 4);
  LCubics := TList<TSVGPathSegment>.Create;
  try
    for LIndex := 0 to LSegmentCount - 1 do
    begin
      LSegmentStartAngle := LStartAngle + LIndex * LAngleStep;
      LSegmentEndAngle := LSegmentStartAngle + LAngleStep;
      CalculatePoint(LSegmentStartAngle, LPoint1X, LPoint1Y, LDerivative1X, LDerivative1Y);
      CalculatePoint(LSegmentEndAngle, LPoint2X, LPoint2Y, LDerivative2X, LDerivative2Y);
      FillChar(LSegment, SizeOf(LSegment), 0);
      LSegment.Command := 'C';
      LSegment.X1 := LPoint1X + LControlFactor * LDerivative1X;
      LSegment.Y1 := LPoint1Y + LControlFactor * LDerivative1Y;
      LSegment.X2 := LPoint2X - LControlFactor * LDerivative2X;
      LSegment.Y2 := LPoint2Y - LControlFactor * LDerivative2Y;

      if LIndex = LSegmentCount - 1 then
      begin
        LSegment.X := ASegment.X;
        LSegment.Y := ASegment.Y;
      end
      else
      begin
        LSegment.X := LPoint2X;
        LSegment.Y := LPoint2Y;
      end;

      LCubics.Add(LSegment);
    end;

    Result := LCubics.ToArray;
  finally
    LCubics.Free;
  end;
end;

function ParseSVGTransform(const ATransform: string; out AMatrix: TSVGMatrix): Boolean;
var
  LAngle: Double;
  LArgumentCount: Integer;
  LArguments: TArray<Double>;
  LName: string;
  LOperation: TSVGMatrix;
  LTokenizer: TSVGPathTokenizer;
  LValue: Double;

  function ReadFunctionName: string;
  begin
    Result := '';

    LTokenizer.SkipSeparators;

    while (LTokenizer.Position <= Length(LTokenizer.Text)) and
      CharInSet(LTokenizer.Text[LTokenizer.Position], ['a'..'z', 'A'..'Z']) do
    begin
      Result := Result + LTokenizer.Text[LTokenizer.Position];
      Inc(LTokenizer.Position);
    end;
  end;

begin
  AMatrix := TSVGMatrix.Identity;
  LTokenizer.Text := ATransform;
  LTokenizer.Position := 1;

  while LTokenizer.SkipSeparators do
  begin
    LName := ReadFunctionName;

    if LName = '' then
      Exit(False);

    LTokenizer.SkipSeparators;

    if (LTokenizer.Position > Length(LTokenizer.Text)) or (LTokenizer.Text[LTokenizer.Position] <> '(') then
      Exit(False);

    Inc(LTokenizer.Position);
    LArgumentCount := 0;
    SetLength(LArguments, 0);

    while LTokenizer.ReadNumber(LValue) do
    begin
      SetLength(LArguments, LArgumentCount + 1);
      LArguments[LArgumentCount] := LValue;
      Inc(LArgumentCount);
    end;

    LTokenizer.SkipSeparators;

    if (LTokenizer.Position > Length(LTokenizer.Text)) or (LTokenizer.Text[LTokenizer.Position] <> ')') then
      Exit(False);

    Inc(LTokenizer.Position);
    LOperation := TSVGMatrix.Identity;

    if LName = 'matrix' then
    begin
      if LArgumentCount <> 6 then
        Exit(False);

      LOperation.A := LArguments[0];
      LOperation.B := LArguments[1];
      LOperation.C := LArguments[2];
      LOperation.D := LArguments[3];
      LOperation.E := LArguments[4];
      LOperation.F := LArguments[5];
    end
    else
    if LName = 'translate' then
    begin
      if (LArgumentCount < 1) or (LArgumentCount > 2) then
        Exit(False);

      LOperation.E := LArguments[0];

      if LArgumentCount = 2 then
        LOperation.F := LArguments[1];
    end
    else
    if LName = 'scale' then
    begin
      if (LArgumentCount < 1) or (LArgumentCount > 2) then
        Exit(False);

      LOperation.A := LArguments[0];

      if LArgumentCount = 2 then
        LOperation.D := LArguments[1]
      else
        LOperation.D := LArguments[0];
    end
    else
    if LName = 'rotate' then
    begin
      if (LArgumentCount <> 1) and (LArgumentCount <> 3) then
        Exit(False);

      LAngle := DegToRad(LArguments[0]);
      LOperation.A := Cos(LAngle);
      LOperation.B := Sin(LAngle);
      LOperation.C := -Sin(LAngle);
      LOperation.D := Cos(LAngle);

      if LArgumentCount = 3 then
      begin
        LOperation.E := LArguments[1] - LOperation.A * LArguments[1] - LOperation.C * LArguments[2];
        LOperation.F := LArguments[2] - LOperation.B * LArguments[1] - LOperation.D * LArguments[2];
      end;
    end
    else
    if LName = 'skewX' then
    begin
      if LArgumentCount <> 1 then
        Exit(False);

      LOperation.C := Tan(DegToRad(LArguments[0]));
    end
    else
    if LName = 'skewY' then
    begin
      if LArgumentCount <> 1 then
        Exit(False);

      LOperation.B := Tan(DegToRad(LArguments[0]));
    end
    else
      Exit(False);

    AMatrix := AMatrix.Multiply(LOperation);
  end;

  Result := True;
end;

function TransformSVGPath(const ASegments: TSVGPathSegments; const AMatrix: TSVGMatrix): TSVGPathSegments;
var
  LCubicIndex, LIndex: Integer;
  LCubics: TSVGPathSegments;
  LCurrentX, LCurrentY: Double;
  LScale: Double;
  LSegment: TSVGPathSegment;
  LTransformed: TList<TSVGPathSegment>;
  LUniform: Boolean;

  procedure TransformPoint(var AX, AY: Double);
  var
    LNewX: Double;
  begin
    LNewX := AMatrix.A * AX + AMatrix.C * AY + AMatrix.E;
    AY := AMatrix.B * AX + AMatrix.D * AY + AMatrix.F;
    AX := LNewX;
  end;

begin
  LUniform := SameValue(AMatrix.B, 0, EPSILON) and SameValue(AMatrix.C, 0, EPSILON) and
    SameValue(Abs(AMatrix.A), Abs(AMatrix.D), EPSILON);
  LScale := Abs(AMatrix.A);
  LTransformed := TList<TSVGPathSegment>.Create;
  try
    LCurrentX := 0;
    LCurrentY := 0;

    for LIndex := 0 to High(ASegments) do
    begin
      LSegment := ASegments[LIndex];

      case LSegment.Command of
        'M', 'L', 'Z':
          TransformPoint(LSegment.X, LSegment.Y);
        'Q':
          begin
            TransformPoint(LSegment.X1, LSegment.Y1);
            TransformPoint(LSegment.X, LSegment.Y);
          end;
        'C':
          begin
            TransformPoint(LSegment.X1, LSegment.Y1);
            TransformPoint(LSegment.X2, LSegment.Y2);
            TransformPoint(LSegment.X, LSegment.Y);
          end;
        'A':
          if LUniform then
          begin
            LSegment.RadiusX := LSegment.RadiusX * LScale;
            LSegment.RadiusY := LSegment.RadiusY * LScale;

            if AMatrix.A * AMatrix.D < 0 then
            begin
              LSegment.Sweep := not LSegment.Sweep;
              LSegment.Rotation := -LSegment.Rotation;
            end;

            TransformPoint(LSegment.X, LSegment.Y);
          end
          else
          begin
            LCubics := ConvertArcToCubics(LCurrentX, LCurrentY, ASegments[LIndex]);

            for LCubicIndex := 0 to High(LCubics) do
            begin
              TransformPoint(LCubics[LCubicIndex].X1, LCubics[LCubicIndex].Y1);
              TransformPoint(LCubics[LCubicIndex].X2, LCubics[LCubicIndex].Y2);
              TransformPoint(LCubics[LCubicIndex].X, LCubics[LCubicIndex].Y);
              LTransformed.Add(LCubics[LCubicIndex]);
            end;

            LCurrentX := ASegments[LIndex].X;
            LCurrentY := ASegments[LIndex].Y;
            Continue;
          end;
      end;

      LTransformed.Add(LSegment);

      LCurrentX := ASegments[LIndex].X;
      LCurrentY := ASegments[LIndex].Y;
    end;

    Result := LTransformed.ToArray;
  finally
    LTransformed.Free;
  end;
end;

function SimplifySegments(const ASegments: TSVGPathSegments; const ATolerance: Double;
  const ARemoveZeroLength: Boolean): TSVGPathSegments;
var
  LCurrentX, LCurrentY: Double;
  LIndex: Integer;
  LPrevious, LSegment: TSVGPathSegment;
  LPreviousStartX, LPreviousStartY: Double;
  LSimplified: TList<TSVGPathSegment>;

  function IsPointOnSegment(const AStartX, AStartY, AEndX, AEndY, APointX, APointY: Double): Boolean;
  var
    LDeltaX, LDeltaY, LDistance, LLengthSquared, LParameter: Double;
  begin
    LDeltaX := AEndX - AStartX;
    LDeltaY := AEndY - AStartY;
    LLengthSquared := LDeltaX * LDeltaX + LDeltaY * LDeltaY;

    if LLengthSquared < EPSILON then
      Exit(SameValue(APointX, AStartX, ATolerance) and SameValue(APointY, AStartY, ATolerance));

    LParameter := ((APointX - AStartX) * LDeltaX + (APointY - AStartY) * LDeltaY) / LLengthSquared;

    if (LParameter < -EPSILON) or (LParameter > 1 + EPSILON) then
      Exit(False);

    LDistance := Abs((APointX - AStartX) * LDeltaY - (APointY - AStartY) * LDeltaX) / Sqrt(LLengthSquared);

    Result := LDistance <= ATolerance;
  end;

begin
  LSimplified := TList<TSVGPathSegment>.Create;
  try
    LCurrentX := 0;
    LCurrentY := 0;
    LPreviousStartX := 0;
    LPreviousStartY := 0;

    for LIndex := 0 to High(ASegments) do
    begin
      LSegment := ASegments[LIndex];

      case LSegment.Command of
        'Q':
          if IsPointOnSegment(LCurrentX, LCurrentY, LSegment.X, LSegment.Y, LSegment.X1, LSegment.Y1) then
            LSegment.Command := 'L';
        'C':
          if IsPointOnSegment(LCurrentX, LCurrentY, LSegment.X, LSegment.Y, LSegment.X1, LSegment.Y1) and
            IsPointOnSegment(LCurrentX, LCurrentY, LSegment.X, LSegment.Y, LSegment.X2, LSegment.Y2) then
            LSegment.Command := 'L';
      end;

      if LSegment.Command = 'L' then
      begin
        if ARemoveZeroLength and SameValue(LSegment.X, LCurrentX, ATolerance) and SameValue(LSegment.Y, LCurrentY, ATolerance) then
          Continue;

        if (LSimplified.Count > 0) and (LSimplified.Last.Command = 'L') then
        begin
          LPrevious := LSimplified.Last;

          if SameValue(LPrevious.Y, LPreviousStartY, ATolerance) and SameValue(LSegment.Y, LPrevious.Y, ATolerance) and
            (Sign(LSegment.X - LPrevious.X) = Sign(LPrevious.X - LPreviousStartX)) then
          begin
            LPrevious.X := LSegment.X;
            LSimplified[LSimplified.Count - 1] := LPrevious;
            LCurrentX := LSegment.X;
            LCurrentY := LSegment.Y;
            Continue;
          end;

          if SameValue(LPrevious.X, LPreviousStartX, ATolerance) and SameValue(LSegment.X, LPrevious.X, ATolerance) and
            (Sign(LSegment.Y - LPrevious.Y) = Sign(LPrevious.Y - LPreviousStartY)) then
          begin
            LPrevious.Y := LSegment.Y;
            LSimplified[LSimplified.Count - 1] := LPrevious;
            LCurrentX := LSegment.X;
            LCurrentY := LSegment.Y;
            Continue;
          end;
        end;
      end;

      LPreviousStartX := LCurrentX;
      LPreviousStartY := LCurrentY;
      LSimplified.Add(LSegment);
      LCurrentX := LSegment.X;
      LCurrentY := LSegment.Y;
    end;

    Result := LSimplified.ToArray;
  finally
    LSimplified.Free;
  end;
end;

function SerializeSVGPath(const ASegments: TSVGPathSegments; const AFloatPrecision: Integer; const ARemoveUselessClose: Boolean;
  const AKeepZeroLength: Boolean = False): string;
var
  LAbsoluteLength, LRelativeLength: Integer;
  LAbsoluteX, LAbsoluteX1, LAbsoluteX2, LAbsoluteY, LAbsoluteY1, LAbsoluteY2: Double;
  LCurrentX, LCurrentY: Double;
  LEndX, LEndY: Double;
  LHandled, LIsLast, LKeepPrevious, LNextIsMove, LShorthand, LUseRelative: Boolean;
  LIndex: Integer;
  LPreviousCommand: Char;
  LPreviousControlX, LPreviousControlY: Double;
  LRadiusX, LRadiusY, LRotation: Double;
  LRelativeX, LRelativeX1, LRelativeX2, LRelativeY, LRelativeY1, LRelativeY2: Double;
  LSegment: TSVGPathSegment;
  LSegments: TSVGPathSegments;
  LStartX, LStartY: Double;
  LTolerance: Double;
  LWriter: TSVGPathWriter;

  procedure WriteAbsolute(const ACommand: Char; const AValues: array of Double; const ANewX, ANewY: Double);
  var
    LValue: Double;
  begin
    LWriter.WriteCommand(ACommand);

    for LValue in AValues do
      LWriter.WriteNumber(LValue);

    LCurrentX := ANewX;
    LCurrentY := ANewY;
  end;

  procedure WriteRelative(const ACommand: Char; const AValues: array of Double; const ADeltaX, ADeltaY: Double);
  var
    LValue: Double;
  begin
    LWriter.WriteCommand(ACommand);

    for LValue in AValues do
      LWriter.WriteNumber(LValue);

    LCurrentX := LCurrentX + ADeltaX;
    LCurrentY := LCurrentY + ADeltaY;
  end;

begin
  LWriter.StringBuilder := TStringBuilder.Create;
  try
    LWriter.Precision := Max(0, AFloatPrecision);
    LWriter.Resolution := Power(10, -LWriter.Precision);
    LWriter.LastCommand := #0;
    LWriter.LastNumberHadDot := False;
    LTolerance := LWriter.Resolution / 2 + EPSILON;
    LSegments := SimplifySegments(ASegments, LTolerance, not AKeepZeroLength);
    { The current point follows the rounded values that were written; the end point keeps the exact values }
    LCurrentX := 0;
    LCurrentY := 0;
    LStartX := 0;
    LStartY := 0;
    LEndX := 0;
    LEndY := 0;
    LPreviousCommand := #0;
    LPreviousControlX := 0;
    LPreviousControlY := 0;
    LIndex := 0;

    while LIndex <= High(LSegments) do
    begin
      LSegment := LSegments[LIndex];
      LIsLast := LIndex = High(LSegments);
      LNextIsMove := LIsLast or (LSegments[LIndex + 1].Command = 'M');

      if (LSegment.Command = 'M') and (LNextIsMove or (LSegments[LIndex + 1].Command = 'Z')) then
      begin
        if not LIsLast and (LSegments[LIndex + 1].Command = 'Z') then
          Inc(LIndex);

        Inc(LIndex);
        Continue;
      end;

      LHandled := False;
      LKeepPrevious := False;

      case LSegment.Command of
        'Z':
          begin
            if ARemoveUselessClose and LNextIsMove and SameValue(LCurrentX, LStartX, LTolerance) and
              SameValue(LCurrentY, LStartY, LTolerance) then
            begin
              LEndX := LSegment.X;
              LEndY := LSegment.Y;
            end
            else
            if LWriter.LastCommand <> 'z' then
            begin
              LWriter.WriteCommand('z');
              LCurrentX := LStartX;
              LCurrentY := LStartY;
              LEndX := LSegment.X;
              LEndY := LSegment.Y;
            end;

            LPreviousCommand := 'Z';
            LHandled := True;
          end;
        'M':
          begin
            LAbsoluteX := LWriter.RoundValue(LSegment.X);
            LAbsoluteY := LWriter.RoundValue(LSegment.Y);
            LRelativeX := LWriter.RoundValue(LSegment.X - LCurrentX);
            LRelativeY := LWriter.RoundValue(LSegment.Y - LCurrentY);

            if LIndex = 0 then
            begin
              LUseRelative := (High(LSegments) >= 1) and (LSegments[1].Command = 'L') and
                (Length(LWriter.FormatNumber(LWriter.RoundValue(LSegments[1].X - LAbsoluteX))) +
                Length(LWriter.FormatNumber(LWriter.RoundValue(LSegments[1].Y - LAbsoluteY))) <
                Length(LWriter.FormatNumber(LWriter.RoundValue(LSegments[1].X))) +
                Length(LWriter.FormatNumber(LWriter.RoundValue(LSegments[1].Y))));

              if LUseRelative then
                WriteRelative('m', [LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY)
              else
                WriteAbsolute('M', [LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY);
            end
            else
            if LWriter.MeasureLength('M', [LAbsoluteX, LAbsoluteY]) < LWriter.MeasureLength('m', [LRelativeX, LRelativeY]) then
              WriteAbsolute('M', [LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY)
            else
              WriteRelative('m', [LRelativeX, LRelativeY], LRelativeX, LRelativeY);

            LStartX := LCurrentX;
            LStartY := LCurrentY;
            LHandled := True;
          end;
        'L':
          begin
            LAbsoluteX := LWriter.RoundValue(LSegment.X);
            LAbsoluteY := LWriter.RoundValue(LSegment.Y);
            LRelativeX := LWriter.RoundValue(LSegment.X - LCurrentX);
            LRelativeY := LWriter.RoundValue(LSegment.Y - LCurrentY);

            if (LRelativeX = 0) and (LRelativeY = 0) and not AKeepZeroLength then
            begin
              LHandled := True;
              LKeepPrevious := True;
            end
            else
            if ARemoveUselessClose and (LNextIsMove or (LSegments[LIndex + 1].Command = 'Z')) and
              SameValue(LSegment.X, LStartX, LTolerance) and SameValue(LSegment.Y, LStartY, LTolerance) then
            begin
              LWriter.WriteCommand('z');
              LCurrentX := LStartX;
              LCurrentY := LStartY;
              LHandled := True;
            end
            else
            if LRelativeY = 0 then
            begin
              if LWriter.MeasureLength('H', [LAbsoluteX]) < LWriter.MeasureLength('h', [LRelativeX]) then
                WriteAbsolute('H', [LAbsoluteX], LAbsoluteX, LCurrentY)
              else
                WriteRelative('h', [LRelativeX], LRelativeX, 0);

              LHandled := True;
            end
            else
            if LRelativeX = 0 then
            begin
              if LWriter.MeasureLength('V', [LAbsoluteY]) < LWriter.MeasureLength('v', [LRelativeY]) then
                WriteAbsolute('V', [LAbsoluteY], LCurrentX, LAbsoluteY)
              else
                WriteRelative('v', [LRelativeY], 0, LRelativeY);

              LHandled := True;
            end
            else
            begin
              if LWriter.MeasureLength('L', [LAbsoluteX, LAbsoluteY]) < LWriter.MeasureLength('l', [LRelativeX, LRelativeY]) then
                WriteAbsolute('L', [LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY)
              else
                WriteRelative('l', [LRelativeX, LRelativeY], LRelativeX, LRelativeY);

              LHandled := True;
            end;
          end;
        'C':
          begin
            LAbsoluteX := LWriter.RoundValue(LSegment.X);
            LAbsoluteY := LWriter.RoundValue(LSegment.Y);
            LAbsoluteX1 := LWriter.RoundValue(LSegment.X1);
            LAbsoluteY1 := LWriter.RoundValue(LSegment.Y1);
            LAbsoluteX2 := LWriter.RoundValue(LSegment.X2);
            LAbsoluteY2 := LWriter.RoundValue(LSegment.Y2);
            LRelativeX := LWriter.RoundValue(LSegment.X - LCurrentX);
            LRelativeY := LWriter.RoundValue(LSegment.Y - LCurrentY);
            LRelativeX1 := LWriter.RoundValue(LSegment.X1 - LCurrentX);
            LRelativeY1 := LWriter.RoundValue(LSegment.Y1 - LCurrentY);
            LRelativeX2 := LWriter.RoundValue(LSegment.X2 - LCurrentX);
            LRelativeY2 := LWriter.RoundValue(LSegment.Y2 - LCurrentY);

            if LPreviousCommand = 'C' then
              LShorthand := SameValue(LSegment.X1, 2 * LEndX - LPreviousControlX, LTolerance) and
                SameValue(LSegment.Y1, 2 * LEndY - LPreviousControlY, LTolerance)
            else
              LShorthand := SameValue(LSegment.X1, LEndX, LTolerance) and SameValue(LSegment.Y1, LEndY, LTolerance);

            if LShorthand then
            begin
              LAbsoluteLength := LWriter.MeasureLength('S', [LAbsoluteX2, LAbsoluteY2, LAbsoluteX, LAbsoluteY]);
              LRelativeLength := LWriter.MeasureLength('s', [LRelativeX2, LRelativeY2, LRelativeX, LRelativeY]);
              LUseRelative := LRelativeLength <= LAbsoluteLength;

              if LUseRelative then
                WriteRelative('s', [LRelativeX2, LRelativeY2, LRelativeX, LRelativeY], LRelativeX, LRelativeY)
              else
                WriteAbsolute('S', [LAbsoluteX2, LAbsoluteY2, LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY);
            end
            else
            begin
              LAbsoluteLength := LWriter.MeasureLength('C', [LAbsoluteX1, LAbsoluteY1, LAbsoluteX2, LAbsoluteY2, LAbsoluteX,
                LAbsoluteY]);
              LRelativeLength := LWriter.MeasureLength('c', [LRelativeX1, LRelativeY1, LRelativeX2, LRelativeY2, LRelativeX,
                LRelativeY]);

              if LRelativeLength <= LAbsoluteLength then
                WriteRelative('c', [LRelativeX1, LRelativeY1, LRelativeX2, LRelativeY2, LRelativeX, LRelativeY], LRelativeX,
                  LRelativeY)
              else
                WriteAbsolute('C', [LAbsoluteX1, LAbsoluteY1, LAbsoluteX2, LAbsoluteY2, LAbsoluteX, LAbsoluteY], LAbsoluteX,
                  LAbsoluteY);
            end;

            LPreviousControlX := LSegment.X2;
            LPreviousControlY := LSegment.Y2;
            LHandled := True;
          end;
        'Q':
          begin
            LAbsoluteX := LWriter.RoundValue(LSegment.X);
            LAbsoluteY := LWriter.RoundValue(LSegment.Y);
            LAbsoluteX1 := LWriter.RoundValue(LSegment.X1);
            LAbsoluteY1 := LWriter.RoundValue(LSegment.Y1);
            LRelativeX := LWriter.RoundValue(LSegment.X - LCurrentX);
            LRelativeY := LWriter.RoundValue(LSegment.Y - LCurrentY);
            LRelativeX1 := LWriter.RoundValue(LSegment.X1 - LCurrentX);
            LRelativeY1 := LWriter.RoundValue(LSegment.Y1 - LCurrentY);

            if LPreviousCommand = 'Q' then
              LShorthand := SameValue(LSegment.X1, 2 * LEndX - LPreviousControlX, LTolerance) and
                SameValue(LSegment.Y1, 2 * LEndY - LPreviousControlY, LTolerance)
            else
              LShorthand := SameValue(LSegment.X1, LEndX, LTolerance) and SameValue(LSegment.Y1, LEndY, LTolerance);

            if LShorthand then
            begin
              if LWriter.MeasureLength('t', [LRelativeX, LRelativeY]) <= LWriter.MeasureLength('T', [LAbsoluteX, LAbsoluteY]) then
                WriteRelative('t', [LRelativeX, LRelativeY], LRelativeX, LRelativeY)
              else
                WriteAbsolute('T', [LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY);
            end
            else
            begin
              if LWriter.MeasureLength('q', [LRelativeX1, LRelativeY1, LRelativeX, LRelativeY]) <=
                LWriter.MeasureLength('Q', [LAbsoluteX1, LAbsoluteY1, LAbsoluteX, LAbsoluteY]) then
                WriteRelative('q', [LRelativeX1, LRelativeY1, LRelativeX, LRelativeY], LRelativeX, LRelativeY)
              else
                WriteAbsolute('Q', [LAbsoluteX1, LAbsoluteY1, LAbsoluteX, LAbsoluteY], LAbsoluteX, LAbsoluteY);
            end;

            LPreviousControlX := LSegment.X1;
            LPreviousControlY := LSegment.Y1;
            LHandled := True;
          end;
        'A':
          begin
            LAbsoluteX := LWriter.RoundValue(LSegment.X);
            LAbsoluteY := LWriter.RoundValue(LSegment.Y);
            LRelativeX := LWriter.RoundValue(LSegment.X - LCurrentX);
            LRelativeY := LWriter.RoundValue(LSegment.Y - LCurrentY);
            LRadiusX := LWriter.RoundValue(LSegment.RadiusX);
            LRadiusY := LWriter.RoundValue(LSegment.RadiusY);
            LRotation := LWriter.RoundValue(LSegment.Rotation);
            LRelativeLength := LWriter.MeasureLength('a', [LRadiusX, LRadiusY, LRotation, Ord(LSegment.LargeArc),
              Ord(LSegment.Sweep), LRelativeX, LRelativeY]);
            LAbsoluteLength := LWriter.MeasureLength('A', [LRadiusX, LRadiusY, LRotation, Ord(LSegment.LargeArc),
              Ord(LSegment.Sweep), LAbsoluteX, LAbsoluteY]);

            if LRelativeLength <= LAbsoluteLength then
              WriteRelative('a', [LRadiusX, LRadiusY, LRotation, Ord(LSegment.LargeArc), Ord(LSegment.Sweep), LRelativeX,
                LRelativeY], LRelativeX, LRelativeY)
            else
              WriteAbsolute('A', [LRadiusX, LRadiusY, LRotation, Ord(LSegment.LargeArc), Ord(LSegment.Sweep), LAbsoluteX,
                LAbsoluteY], LAbsoluteX, LAbsoluteY);

            LHandled := True;
          end;
      end;

      if LHandled and (LSegment.Command <> 'Z') then
      begin
        LEndX := LSegment.X;
        LEndY := LSegment.Y;

        if not LKeepPrevious then
          LPreviousCommand := LSegment.Command;
      end;

      Inc(LIndex);
    end;

    Result := LWriter.StringBuilder.ToString;
  finally
    LWriter.StringBuilder.Free;
  end;
end;

function OptimizeSVGPathData(const APathData: string; const AFloatPrecision: Integer = 3;
  const ARemoveUselessClose: Boolean = True): string;
begin
  Result := SerializeSVGPath(ParseSVGPath(APathData), AFloatPrecision, ARemoveUselessClose);
end;

{ Document }

function IsWhitespace(const AText: string): Boolean;
var
  LChar: Char;
begin
  for LChar in AText do
  if not CharInSet(LChar, [' ', #9, #10, #13]) then
    Exit(False);

  Result := True;
end;

function IsWhitespaceOrComment(const ANode: TSVGNode): Boolean;
begin
  Result := (ANode.NodeType = ntComment) or (ANode.NodeType = ntText) and IsWhitespace(ANode.Text);
end;

function CollapseWhitespace(const AText: string): string;
var
  LIndex: Integer;
  LStringBuilder: TStringBuilder;
  LWasSpace: Boolean;
begin
  LStringBuilder := TStringBuilder.Create(Length(AText));
  try
    LWasSpace := False;

    for LIndex := 1 to Length(AText) do
    if CharInSet(AText[LIndex], [' ', #9, #10, #13]) then
    begin
      if not LWasSpace and (LStringBuilder.Length > 0) then
        LStringBuilder.Append(' ');

      LWasSpace := True;
    end
    else
    begin
      LStringBuilder.Append(AText[LIndex]);
      LWasSpace := False;
    end;

    Result := TrimRight(LStringBuilder.ToString);
  finally
    LStringBuilder.Free;
  end;
end;

function MinifyColor(const AValue: string): string;
var
  LColor: string;
  LComponent: Double;
  LComponents: array [0..2] of Integer;
  LIndex: Integer;
  LTokenizer: TSVGPathTokenizer;
begin
  Result := AValue;
  LColor := Trim(AValue);

  if (Length(LColor) = 7) and (LColor[1] = '#') then
  begin
    LColor := LowerCase(LColor);

    if (LColor[2] = LColor[3]) and (LColor[4] = LColor[5]) and (LColor[6] = LColor[7]) then
      Result := '#' + LColor[2] + LColor[4] + LColor[6]
    else
      Result := LColor;
  end
  else
  if (Length(LColor) = 4) and (LColor[1] = '#') then
    Result := LowerCase(LColor)
  else
  if SameText(Copy(LColor, 1, 4), 'rgb(') and (LColor[Length(LColor)] = ')') and (Pos('%', LColor) = 0) then
  begin
    LTokenizer.Text := Copy(LColor, 5, Length(LColor) - 5);
    LTokenizer.Position := 1;

    for LIndex := 0 to 2 do
    begin
      if not LTokenizer.ReadNumber(LComponent) then
        Exit;

      LComponents[LIndex] := Integer(EnsureRange(Round(LComponent), 0, 255));
    end;

    if LTokenizer.SkipSeparators then
      Exit;

    Result := MinifyColor(Format('#%.2x%.2x%.2x', [LComponents[0], LComponents[1], LComponents[2]]));
  end;
end;

function IsFillOnlyPath(const ANode: TSVGNode): Boolean;
var
  LNode: TSVGNode;
  LStroke, LStyle: string;
begin
  if not ANode.IsElement('path') or not ANode.HasAttribute('d') then
    Exit(False);

  if ANode.HasAttribute('marker-start') or ANode.HasAttribute('marker-mid') or ANode.HasAttribute('marker-end') or
    ANode.HasAttribute('clip-path') or ANode.HasAttribute('mask') or ANode.HasAttribute('filter') then
    Exit(False);

  LNode := ANode;

  while Assigned(LNode) and (LNode.NodeType = ntElement) do
  begin
    LStroke := LNode.GetAttribute('stroke', 'none');

    if (LStroke <> 'none') and (LStroke <> '') then
      Exit(False);

    LStyle := LNode.GetAttribute('style');

    if (Pos('stroke', LStyle) > 0) or (Pos('marker', LStyle) > 0) then
      Exit(False);

    if (Pos('url(', LNode.GetAttribute('fill')) > 0) or (Pos('url(', LStyle) > 0) then
      Exit(False);

    if LNode.HasAttribute('class') then
      Exit(False);

    LNode := LNode.Parent;
  end;

  Result := True;
end;

function FormatTransform(const AMatrix: TSVGMatrix): string;
begin
  Result := Format('matrix(%s %s %s %s %s %s)', [FloatToStr(AMatrix.A, GInvariantFormatSettings),
    FloatToStr(AMatrix.B, GInvariantFormatSettings), FloatToStr(AMatrix.C, GInvariantFormatSettings),
    FloatToStr(AMatrix.D, GInvariantFormatSettings), FloatToStr(AMatrix.E, GInvariantFormatSettings),
    FloatToStr(AMatrix.F, GInvariantFormatSettings)]);
end;

procedure OptimizeTree(const ARoot: TSVGNode; const AOptions: TSVGOptimizerOptions);
const
  COLOR_ATTRIBUTES: array [0..5] of string = ('fill', 'stroke', 'stop-color', 'flood-color', 'lighting-color', 'color');
var
  LTextDepth: Integer;

  procedure OptimizeNode(const ANode: TSVGNode);
  var
    LAllPaths, LFillOnly, LIsText: Boolean;
    LAttribute: TSVGAttribute;
    LChild: TSVGNode;
    LChildMatrix, LMatrix: TSVGMatrix;
    LColorIndex, LIndex: Integer;
    LSegments: TSVGPathSegments;
  begin
    if ANode.NodeType = ntElement then
    begin
      for LIndex := 0 to ANode.Attributes.Count - 1 do
      begin
        LAttribute := ANode.Attributes[LIndex];

        if AOptions.CleanupAttributeValues and (LAttribute.Name <> 'xml:space') then
          LAttribute.Value := CollapseWhitespace(LAttribute.Value);

        if AOptions.MinifyColors then
          for LColorIndex := 0 to High(COLOR_ATTRIBUTES) do
          if LAttribute.Name = COLOR_ATTRIBUTES[LColorIndex] then
            LAttribute.Value := MinifyColor(LAttribute.Value);

        ANode.Attributes[LIndex] := LAttribute;
      end;

      if AOptions.ApplyTransforms and ANode.IsElement('g') and (ANode.Attributes.Count = 1) and ANode.HasAttribute('transform') and
        (ANode.Children.Count > 0) then
      begin
        LAllPaths := ParseSVGTransform(ANode.GetAttribute('transform'), LMatrix);

        if LAllPaths then
          for LChild in ANode.Children do
          if not IsWhitespaceOrComment(LChild) and (not IsFillOnlyPath(LChild) or
            (LChild.HasAttribute('transform') and not ParseSVGTransform(LChild.GetAttribute('transform'), LChildMatrix))) then
          begin
            LAllPaths := False;
            Break;
          end;

        if LAllPaths then
        begin
          for LChild in ANode.Children do
          if LChild.NodeType = ntElement then
          begin
            if LChild.HasAttribute('transform') then
            begin
              ParseSVGTransform(LChild.GetAttribute('transform'), LChildMatrix);
              LChildMatrix := LMatrix.Multiply(LChildMatrix);
            end
            else
              LChildMatrix := LMatrix;

            LChild.SetAttribute('transform', FormatTransform(LChildMatrix));
          end;

          ANode.RemoveAttribute('transform');
        end;
      end;
    end;

    LIsText := ANode.IsElement('text') or ANode.IsElement('tspan') or ANode.IsElement('textPath') or ANode.IsElement('style') or
      ANode.IsElement('script');

    if LIsText then
      Inc(LTextDepth);

    LIndex := 0;

    while LIndex < ANode.Children.Count do
    begin
      LChild := ANode.Children[LIndex];

      case LChild.NodeType of
        ntComment:
          if AOptions.RemoveComments then
          begin
            ANode.Children.Delete(LIndex);
            Continue;
          end;
        ntProcessingInstruction, ntDocType:
          if AOptions.RemoveProlog then
          begin
            ANode.Children.Delete(LIndex);
            Continue;
          end;
        ntText:
          if AOptions.RemoveWhitespace and (LTextDepth = 0) and IsWhitespace(LChild.Text) then
          begin
            ANode.Children.Delete(LIndex);
            Continue;
          end;
        ntElement:
          begin
            if AOptions.RemoveMetadata and (LChild.IsElement('metadata') or LChild.IsElement('title') or LChild.IsElement('desc')) then
            begin
              ANode.Children.Delete(LIndex);
              Continue;
            end;

            OptimizeNode(LChild);
          end;
      end;

      Inc(LIndex);
    end;

    if LIsText then
      Dec(LTextDepth);

    if ANode.IsElement('path') and ANode.HasAttribute('d') then
    begin
      LSegments := ParseSVGPath(ANode.GetAttribute('d'));
      LFillOnly := IsFillOnlyPath(ANode);

      if AOptions.ApplyTransforms and ANode.HasAttribute('transform') and LFillOnly and
        ParseSVGTransform(ANode.GetAttribute('transform'), LMatrix) then
      begin
        LSegments := TransformSVGPath(LSegments, LMatrix);
        ANode.RemoveAttribute('transform');
        ANode.SetAttribute('d', SerializeSVGPath(LSegments, AOptions.FloatPrecision, AOptions.RemoveUselessClose, False));
      end
      else
      if AOptions.ConvertPathData then
        ANode.SetAttribute('d', SerializeSVGPath(LSegments, AOptions.FloatPrecision, AOptions.RemoveUselessClose and LFillOnly,
          not LFillOnly));
    end;
  end;

  procedure CollapseGroups(const ANode: TSVGNode);
  var
    LChild, LGrandchild: TSVGNode;
    LGrandchildIndex, LIndex: Integer;
  begin
    LIndex := 0;

    while LIndex < ANode.Children.Count do
    begin
      LChild := ANode.Children[LIndex];

      if LChild.NodeType = ntElement then
      begin
        CollapseGroups(LChild);

        if LChild.IsElement('g') and (LChild.Attributes.Count = 0) then
        begin
          for LGrandchildIndex := 0 to LChild.Children.Count - 1 do
          begin
            LGrandchild := LChild.Children[LGrandchildIndex];
            LGrandchild.Parent := ANode;
            ANode.Children.Insert(LIndex + 1 + LGrandchildIndex, LGrandchild);
          end;

          LChild.Children.OwnsObjects := False;
          LChild.Children.Clear;
          ANode.Children.Delete(LIndex);
          Continue;
        end;

        if (LChild.IsElement('g') or LChild.IsElement('defs')) and (LChild.Children.Count = 0) then
        begin
          ANode.Children.Delete(LIndex);
          Continue;
        end;
      end;

      Inc(LIndex);
    end;
  end;

begin
  LTextDepth := 0;
  OptimizeNode(ARoot);

  if AOptions.CollapseGroups then
    CollapseGroups(ARoot);
end;

function OptimizeSVG(const ASource: string; const AOptions: TSVGOptimizerOptions): string;
var
  LRoot: TSVGNode;
begin
  LRoot := ParseSVGXML(ASource);
  try
    OptimizeTree(LRoot, AOptions);
    Result := SerializeSVGXML(LRoot, AOptions.Pretty, AOptions.Indent);
  finally
    LRoot.Free;
  end;
end;

initialization

  GInvariantFormatSettings := TFormatSettings.Invariant;

end.
