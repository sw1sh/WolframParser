#!/usr/bin/env wolframscript
(* Replay the W15 Desktop corpus with frozen advances. Only W15 record mode needs a front end.
   Set W15_LAYOUT_CORPUS to the directory containing w15_linewrap_golden.json and
   w15_linewrap_options_matrix.json, and W15_LAYOUT_METRICS to a scratch JSON file.
   Set W15_LAYOUT_RECORD_METRICS=1 once on W15 Desktop. Replay on any kernel. *)
$ProgressReporting = False;
root = ParentDirectory[DirectoryName[$InputFileName]];
kernel = FileNameJoin[{root, "Parser", "Kernel"}];
Get[FileNameJoin[{kernel, "WolframLanguageReader.wl"}]];
Print["Kernel: ", $Version, "; layout names after Reader: ", Length[Names["Wolfram`Parser`Languages`WolframLanguageLayout`*"]]];
Get[FileNameJoin[{kernel, "Languages", "WolframLanguageLayout.wl"}]];

corpusDir = Environment["W15_LAYOUT_CORPUS"];
metricsFile = Environment["W15_LAYOUT_METRICS"];
If[!StringQ[corpusDir] || !StringQ[metricsFile],
    Print["Set W15_LAYOUT_CORPUS and W15_LAYOUT_METRICS."]; Exit[2]];
golden = Import[FileNameJoin[{corpusDir, "w15_linewrap_golden.json"}], "RawJSON"];
optionRows = Import[FileNameJoin[{corpusDir, "w15_linewrap_options_matrix.json"}], "RawJSON"];
If[!AssociationQ[golden] || !ListQ[optionRows], Exit[2]];

(* The archived input is a held box expression. Only inert boxes and their strings are read. *)
boxExpression[text_String] := Module[{held = ImportString[text, {"WL", "HeldExpressions"}]},
    If[MatchQ[held, {HoldComplete[_BoxData]}] &&
        FreeQ[held, _Symbol?(Function[symbol, !MemberQ[{HoldComplete, BoxData, RowBox, List, FractionBox, SqrtBox,
            SuperscriptBox, SubscriptBox, SubsuperscriptBox}, Unevaluated[symbol]], HoldAllComplete]), {1, Infinity}, Heads -> True],
        ReleaseHold[First[held]],
        Failure["CorpusBox", <|"Input" -> text|>]
    ]
];
boxAt[box_, {}] := box;
boxAt[BoxData[box_], {0, rest___}] := boxAt[box, {rest}];
boxAt[RowBox[boxes_List], {i_Integer, rest___}] := boxAt[boxes[[i + 1]], {rest}];

options["Input_LineIndent_0"] := {LineIndent -> 0};
options["Input_LineIndent_2"] := {LineIndent -> 2};
options["Input_MaxFrac_025"] := {LineIndentMaxFraction -> 0.25};
options["Input_ProgramCode_LBA"] := {LinebreakAdjustments -> {0.5, 10, 100, 1, 0.5}};
options[_] := {};
caseList = golden["cases"];
cases = Association[(#["id"] -> #) & /@ caseList];
prepare[c_, style_, extra_] := Module[{boxes = boxExpression[c["boxes"]], printDefaults},
    If[FailureQ[boxes], Print[boxes]; Exit[2]];
    (* ExportPacket["PDF"] uses Core.nb's Printout style. The explicit linebreak
       adjustments in the options matrix still take precedence. *)
    printDefaults = If[style === "Input" && FreeQ[extra, LinebreakAdjustments],
        {LinebreakAdjustments -> {0.85, 2, 10, 1, 1}}, {}];
    <|"id" -> c["id"], "style" -> style, "boxes" -> boxes,
        "ir" -> WolframLanguageBreakStructure[boxes, "CellStyle" -> style, Sequence @@ Join[extra, printDefaults]]|>
];
{buildSeconds, prepared} = AbsoluteTiming[Join[
    prepare[#, #["style"], {}] & /@ caseList,
    prepare[cases[#["id"]], #["style"], options[#["config"]]] & /@ optionRows
]];
If[!AllTrue[prepared, AssociationQ[#["ir"]] &], Print["Invalid layout structure."]; Exit[2]];

measurementBox[cell_, item_] := If[item["kind"] === "Box", boxAt[cell["boxes"], item["boxPath"]], item["text"]];
advanceKey[cell_, item_] := If[item["kind"] === "Box",
    cell["style"] <> ":box:" <> cell["id"] <> ":" <> StringRiffle[IntegerString /@ item["boxPath"], "/"],
    cell["style"] <> ":text:" <> item["text"]
];
measuredItemQ[item_] := !MemberQ[{"Em", "Gap", "HardBreak"}, item["kind"]] && !KeyExistsQ[item, "em"];

If[Environment["W15_LAYOUT_RECORD_METRICS"] === "1",
    metricPairs = DeleteDuplicatesBy[Flatten[Function[cell,
        {advanceKey[cell, #], cell["style"], measurementBox[cell, #]} & /@
            Select[cell["ir"]["measureItems"], measuredItemQ]
    ] /@ prepared, 1], First];
    readings = UsingFrontEnd[Association[Function[pair,
        With[{b = FrontEndExecute[FrontEnd`ExportPacket[Cell[BoxData[pair[[3]]], pair[[2]], PageWidth -> Infinity,
            CellMargins -> {{0, 0}, {0, 0}}], "BoundingBox"]]},
            pair[[1]] -> If[MatchQ[b, {{{_?NumericQ, _?NumericQ}, {_?NumericQ, _?NumericQ}}, _?NumericQ}],
                b[[1, 2, 1]] - b[[1, 1, 1]], Missing["BoundingBox"]]
        ]
    ] /@ metricPairs]];
    If[!AllTrue[Values[readings], NumericQ], Print["Missing Desktop measurements: ", Keys[Select[readings, !NumericQ[#] &]]]; Exit[2]];
    Export[metricsFile, readings, "RawJSON"];
    Print["Recorded Desktop metric requests: ", Length[readings]];
];

readings = Import[metricsFile, "RawJSON"];
If[!AssociationQ[readings], Exit[2]];
measure[cell_] := Association[Function[item, item["id"] -> Switch[item["kind"],
    "Em", 13., "Gap", 13. item["em"], "HardBreak", 0.,
    _, If[KeyExistsQ[item, "em"], 13. item["em"], Lookup[readings, advanceKey[cell, item], Missing["Advance"]]]
]] /@ cell["ir"]["measureItems"]];
{measureSeconds, measured} = AbsoluteTiming[measure /@ prepared];
If[!AllTrue[measured, AllTrue[Values[#], NumericQ] &], Print["Metrics file needs regeneration."]; Exit[2]];

(* Cairo prints at 0.72 of the screen advances. In unscaled units, repeated
   7.8pt glyphs fit through 148.2pt at PageWidth 200 and 304.2pt at 360.
   The next glyph overflows at 156pt and 312pt, respectively. A 50pt allowance
   is inside both measured intervals. The separate BoundingBox packet uses
   screen margins of 66pt and 10pt. *)
contentWidth[page_] := page - 50;
{solveSeconds, results} = AbsoluteTiming[
    Join[
        With[{cells = Take[prepared, Length[caseList]], advances = Take[measured, Length[caseList]]},
            WolframLanguageLineLayout[(#["ir"] & /@ cells), advances, PageWidth -> contentWidth[#]] & /@ golden["pageWidthsPt"]],
        {WolframLanguageLineLayout[(#["ir"] & /@ Drop[prepared, Length[caseList]]),
            Drop[measured, Length[caseList]], PageWidth -> contentWidth[360]]}
    ]
];
If[!AllTrue[Flatten[results, 1], ListQ], Print["Layout returned failures: ", Cases[results, _Failure, Infinity]]; Exit[2]];

displayLine[cell_, line_] := Module[{runs = cell["ir"]["runs"], decorations},
    decorations = Association[Function[i, i["id"] -> i["text"]] /@
        Select[cell["ir"]["measureItems"], #["kind"] === "Decoration" &]];
    StringJoin[Lookup[decorations, line["startDecorationId"], ""],
        (#["display"] & /@ Take[runs, {line["from"] + 1, line["to"]}]),
        Lookup[decorations, line["endDecorationId"], ""]]
];
(* PDF extraction inserts spacing at glyph boundaries. Align the non-whitespace display sequence
   before comparing line boundaries. Record glyph/projection differences separately. *)
normalize[line_String] := StringDelete[line, {" ", "\t", "\n", "\r", "\[NonBreakingSpace]"}];
score[cell_, ref_, lines_, category_, width_] := Module[{expected, actual, indents, matched},
    expected = normalize /@ ref["visualLines"];
    actual = normalize /@ (displayLine[cell, #] & /@ lines);
    indents = ref["visualIndentsEm"];
    matched = expected === actual;
    <|"id" -> cell["id"], "category" -> category, "widthPt" -> width,
        "lineCount" -> Length[expected] === Length[actual], "breaks" -> matched,
        "indentEligible" -> Length[expected] === Length[indents],
        "indent" -> (matched && Length[expected] === Length[indents] &&
            Max[Abs[indents - (#["indentEm"] & /@ lines)]] < 0.01),
        "projection" -> (StringDelete[StringJoin[expected], "\[Continuation]"] ===
            StringDelete[StringJoin[actual], "\[Continuation]"]),
        "expected" -> expected, "actual" -> actual,
        "expectedIndentsEm" -> indents, "actualIndentsEm" -> (#["indentEm"] & /@ lines)|>
];
report = Flatten[Table[With[{ref = caseList[[i]]["wrappedByPageWidth"][IntegerString[golden["pageWidthsPt"][[w]]]]},
    score[prepared[[i]], ref, results[[w, i]],
        Which[caseList[[i]]["category"] === "math_2d", "2D",
            Length[ref["visualLines"]] =!= Length[ref["visualIndentsEm"]], "PDFMismatch", True, "Aligned"],
        golden["pageWidthsPt"][[w]]]
], {w, Length[golden["pageWidthsPt"]]}, {i, Length[caseList]}], 1];
report = Join[report, Table[Append[score[prepared[[Length[caseList] + i]], optionRows[[i]]["pageWidth360"],
    Last[results][[i]], "Options", 360], "config" -> optionRows[[i]]["config"]], {i, Length[optionRows]}]];
Scan[Function[category, With[{rows = Select[report, #["category"] === category &]},
    Print[category, " rows=", Length[rows], " exact breaks=", Count[(#["breaks"] & /@ rows), True],
        " exact breaks and indents=", Count[(#["indent"] & /@ rows), True],
        " line count=", Count[(#["lineCount"] & /@ rows), True],
        " fully aligned text=", Count[(#["projection"] & /@ rows), True]]
]], {"Aligned", "PDFMismatch", "2D", "Options"}];
mathIndex = First[FirstPosition[Lookup[caseList, "category"], "math_2d"]];
mathCase = prepared[[mathIndex]];
mathWidthDeltas = Table[Module[{ref, lines},
    ref = caseList[[mathIndex]]["wrappedByPageWidth"][IntegerString[width]]["bbox"]["width"];
    lines = WolframLanguageLineLayout[mathCase["ir"], measured[[mathIndex]], PageWidth -> width - 76];
    N[Max[#["width"] & /@ lines] - ref]
], {width, golden["pageWidthsPt"]}];
Print["2D screen BoundingBox width deltas (pt): ", mathWidthDeltas];
Print["Timing seconds: structure (", Length[prepared], " cells) ", buildSeconds, ", metrics ", measureSeconds,
    ", solve (", Length[report], " cells) ", solveSeconds];
reportFile = Environment["W15_LAYOUT_REPORT"];
If[StringQ[reportFile], Export[reportFile, report, "RawJSON"]];
