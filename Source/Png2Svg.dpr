program Png2Svg;

{$APPTYPE CONSOLE}

{$WEAKLINKRTTI ON}
{$RTTI EXPLICIT METHODS([]) PROPERTIES([]) FIELDS([])}

uses
  System.Classes,
  System.StrUtils,
  System.SysUtils,
  Png2Svg.Classes in 'Png2Svg.Classes.pas',
  Png2Svg.Optimizer in 'Png2Svg.Optimizer.pas';

var
  LOptions: TPng2SvgOptions;
  LShowUsage: Boolean;
  LSource,LDestination: string;

  procedure GetParams;
  var
    LIndex: Integer;
    LParam: string;
  begin
    Include(LOptions, psSaveSvg);

    for LIndex := 1 to ParamCount do
    begin
      LParam := ParamStr(LIndex);

      if MatchStr(LParam, ['-?', '-h', '-help', '--help']) then
        LShowUsage := True
      else
      if LParam = '-ia' then
        Include(LOptions, psIgnoreAlpha)
      else
      if LParam = '-log' then
        Include(LOptions, psShowLog)
      else
      if LParam = '-nm' then
        Include(LOptions, psNoPixelMerge)
      else
      if LParam = '-m' then
        Include(LOptions, psMinify)
      else
      if LParam = '-o' then
        Include(LOptions, psOutputSvg)
      else
      if LParam = '-optimize' then
        Include(LOptions, psOptimize)
      else
      if LParam = '-p' then
        Include(LOptions, psUsePathElement)
      else
      if LSource.IsEmpty then
        LSource := LParam
      else
      if LDestination.IsEmpty then
        LDestination := LParam
      else
        Break;
    end;
  end;

  procedure ShowUsage;
  begin
    Writeln('Converts png files to pixel-perfect svg files.');
    Writeln;
    Writeln('Usage:');
    Writeln('  png2svg [-ia][-log][-nm][-m][-o][-optimize][-p] <png filename|directory> [<svg filename|directory>]');
    Writeln;
    Writeln('Params:');
    Writeln('  -ia        Ignore alpha channel');
    Writeln('  -log       Show log');
    Writeln('  -nm        No pixel merge');
    Writeln('  -m         Minify');
    Writeln('  -o         Output svg to the console instead of a file');
    Writeln('  -optimize  Optimize svg');
    Writeln('  -p         Use path element');
    Writeln('  -help      Show usage');
    Writeln;
    Writeln('Examples:');
    Writeln('  png2svg Example.png');
    Writeln('  png2svg "C:\pngs\Example.png" "C:\svgs\Named.svg"');
    Writeln('  png2svg -p -m -optimize "C:\pngs" "C:\svgs"');
  end;

  function GetDestination: string;
  const
    DIRECTORY_NOT_FOUND = 'The specified directory "%s" is not found';
    SVG_EXT = '.svg';
  var
    LPath, LSourcePath, LSvgFilename: string;
  begin
    Result := LDestination;

    LSourcePath := ExtractFilepath(LSource);
    LSvgFilename := ChangeFileExt(ExtractFilename(LSource), SVG_EXT);

    if Result.IsEmpty then
      Result := LSourcePath + LSvgFilename
    else
    if DirectoryExists(Result) then
      Result := IncludeTrailingPathDelimiter(Result) + LSvgFilename
    else
    if DirectoryExists(LSourcePath + Result) then
      Result := IncludeTrailingPathDelimiter(LSourcePath + Result) + LSvgFilename
    else
    if ExtractFileExt(Result).IsEmpty then
    begin
      if not FileExists(Result) then
        raise EDirectoryNotFoundException.Create(Format(DIRECTORY_NOT_FOUND, [Result]));
    end
    else
    begin
      if not DirectoryExists(ExtractFilepath(Result)) and DirectoryExists(LSourcePath + ExtractFilepath(Result)) then
        Result := LSourcePath + Result;

      LPath := ExtractFilepath(Result);

      if not LPath.IsEmpty and not DirectoryExists(LPath) then
        raise EDirectoryNotFoundException.Create(Format(DIRECTORY_NOT_FOUND, [LPath]));
    end;
  end;

  function GetPngFiles: TStringList;
  var
    LSearchRec: TSearchRec;
    LPath: string;
  begin
    Result := TStringList.Create;

    LPath := IncludeTrailingPathDelimiter(LSource);

    if FindFirst(LPath + '*.png', faAnyFile, LSearchRec) = 0 then
    begin
      repeat
        Result.Add(LPath + LSearchRec.Name);
      until FindNext(LSearchRec) <> 0;

      FindClose(LSearchRec);
    end;
  end;

var
  LIndex: Integer;
  LPngFiles: TStringList;
begin
  try
    GetParams;

    if LShowUsage then
    begin
      ShowUsage;
      Exit;
    end;

    if LSource.IsEmpty then
    begin
      Writeln('No png file or directory specified.');
      Writeln;
      ShowUsage;
      Exit;
    end;

    with TPng2Svg.Create(LOptions) do
    try
      if DirectoryExists(LSource) then
      begin
        LPngFiles := GetPngFiles;
        try
          for LIndex := 0 to LPngFiles.Count - 1 do
          begin
            LSource := LPngFiles[LIndex];

            FilenamePng := LSource;
            FilenameSvg := GetDestination;

            Convert;
          end;
        finally
          LPngFiles.Free;
        end;
      end
      else
      if FileExists(LSource) then
      begin
        FilenamePng := LSource;
        FilenameSvg := GetDestination;

        Convert;
      end
      else
        raise EFileNotFoundException.Create(Format('The specified file "%s" is not found', [LSource]));
    finally
      Free;
    end;
  except
    on E: Exception do
      Writeln(E.Message);
  end;
end.
