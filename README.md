# Png2Svg [![License](https://img.shields.io/badge/License-MIT-yellowgreen.svg)](https://opensource.org/licenses/MIT) 

Png to pixel-perfect svg conversion class and svg optimizer for Delphi.

### Png
<img src="./Assets/Save_as.png" width="32" height="32"><img src="./Assets/Save_as.png" width="64" height="64"><img src="./Assets/Save_as.png" width="128" height="128"><img src="./Assets/Save_as.png" width="256" height="256">

### Svg
<img src="./Assets/Save_as.svg" width="32" height="32"><img src="./Assets/Save_as.svg" width="64" height="64"><img src="./Assets/Save_as.svg" width="128" height="128"><img src="./Assets/Save_as.svg" width="256" height="256">

## Command line 

### Usage

```
png2svg [-ia][-log][-nm][-m][-o][-optimize][-p] <png filename|directory> [<svg filename|directory>]
```

### Params

|Param|Description|
|-----|-----------|
|-ia|Ignore alpha channel|
|-log|Show log|
|-nm|No pixel merge|
|-m|Minify|
|-o|Output svg to the console instead of a file|
|-optimize|Optimize svg|
|-p|Use path element|
|-help|Show usage (also `-h`, `--help`, and `-?`)|

### Examples

|Command|Description|
|-------|-----------|
|png2svg "C:\pngs\Example.png"|Converts "C:\pngs\Example.png" to "C:\pngs\Example.svg"|
|png2svg "C:\pngs\Example.png" "C:\svgs\Named.svg"|Converts "C:\pngs\Example.png" to "C:\svgs\Named.svg"|
|png2svg "C:\pngs\Example.png" Test.svg|Converts "C:\pngs\Example.png" to "C:\pngs\Test.svg"|
|png2svg Example.png|Converts Example.png in current directory to Example.svg|
|png2svg "C:\pngs\\"|Converts all png files in the "C:\pngs\\" directory with svg extension|
|png2svg "C:\pngs\\" svgs|Converts all png files from directory "C:\pngs\\" to directory "C:\pngs\svgs\\" with svg extension|
|png2svg "C:\pngs\\" "C:\svgs\\"|Converts all png files from directory "C:\pngs\\" to directory "C:\svgs\\" with svg extension|
|png2svg -p -m -optimize Example.png|Converts Example.png to Example.svg using path elements, optimized and minified|

## Svg optimizer

The `-optimize` param runs the generated svg through the optimizer in the `Png2Svg.Optimizer` unit. The output is indented, or written
without whitespace when `-m` is also given. The optimizer has the most effect together with `-p`, because it rewrites the path data.

The unit has no dependency on the conversion class, so it can also be used on its own for any svg:

```pascal
uses
  Png2Svg.Optimizer;

LOptimizedSvg := OptimizeSVG(LSvg, TSVGOptimizerOptions.Default);
```

### Options

`-optimize` uses `TSVGOptimizerOptions.Default`. The options can be changed when `OptimizeSVG` is called from code.

|Option|Default|Description|
|------|-------|-----------|
|ApplyTransforms|True|Apply the transform attribute of a fill-only path, or of a group of them, into the path data|
|CleanupAttributeValues|True|Collapse whitespace in attribute values|
|CollapseGroups|True|Remove groups without attributes and empty groups and defs|
|ConvertPathData|True|Rewrite path data in the shortest form|
|FloatPrecision|3|Number of decimals in path data|
|Indent|Two spaces|Indentation used when Pretty is set|
|MinifyColors|True|Write colors in lower case and in the shortest hex form|
|Pretty|False|Write each element indented on its own line|
|RemoveComments|True|Remove comments|
|RemoveMetadata|True|Remove metadata, title, and desc elements|
|RemoveProlog|True|Remove the xml declaration, processing instructions, and doctype|
|RemoveUselessClose|True|Replace a closing line with z and remove a close that has no effect in fill-only paths|
|RemoveWhitespace|True|Remove whitespace between elements|

## License

[MIT](https://github.com/TextEditorPro/Png2Svg/blob/main/LICENSE)

## Connect

https://www.linkedin.com/in/lassemarkusrautiainen/

## Donations

https://ko-fi.com/texteditorpro
