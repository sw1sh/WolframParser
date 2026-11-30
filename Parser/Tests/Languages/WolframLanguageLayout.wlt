Needs["Wolfram`Parser`Languages`WolframLanguageLayout`"]

layoutTestMeasure[items_] := Association[Function[item, item["id"] -> Switch[item["kind"],
    "Em", 10., "Gap", 10. item["em"], "HardBreak", 0., "Box", 70.,
    _, 6. StringLength[item["text"]]
]] /@ items]
layoutTestText[ir_, line_] := StringJoin[#["text"] & /@ Take[ir["runs"], {line["from"] + 1, line["to"]}]]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure[BoxData[RowBox[{"f","[",RowBox[{"alpha",",","beta"}],"]"}]]], lines},
        lines = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 52];
        {layoutTestText[ir, #] & /@ lines, Round[(#["indentEm"] & /@ lines), 0.0001]}
    ],
    {{"f[alpha,", "beta]"}, {0., 0.6534}},
    TestID -> "Stays at argument level after the comma"
]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure[RowBox[{"one", "\n", "\n", "two"}],
        "CellStyle" -> "Code"], lines},
        lines = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 5];
        {layoutTestText[ir, #] & /@ lines, #["kind"] & /@ lines, #["overflow"] & /@ lines}
    ],
    {{"one", "", "two"}, {"Hard", "Hard", "End"}, {True, False, True}},
    TestID -> "Code preserves explicit and empty lines with soft breaking disabled"
]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure[RowBox[{"a", " ", "+", " ", "b"}]], line},
        line = First[WolframLanguageLineLayout[ir, layoutTestMeasure]];
        {layoutTestText[ir, line], Cases[ir["breaks"], break_ /; break["kind"] === "ImplicitTimes"]}
    ],
    {"a + b", {}},
    TestID -> "Operator spacing is not an implicit product"
]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure[RowBox[{"2", " ", "3"}],
        AutoMultiplicationSymbol -> {"Numbers"}], marks},
        marks = Select[ir["runs"], #["kind"] === "Multiplication" &];
        {#["text"] & /@ marks, #["display"] & /@ marks, StringJoin[#["text"] & /@ ir["runs"]]}
    ],
    {{""}, {"\[Times]"}, "2 3"},
    TestID -> "A generated multiplication sign is display-only"
]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure[RowBox[{"x", "->", FractionBox["numerator", "denominator"]}]],
        requests, lines},
        requests = Select[ir["measureItems"], #["kind"] === "Box" &];
        lines = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 45];
        {#["boxPath"] & /@ requests, AnyTrue[lines, #["overflow"] &]}
    ],
    {{{2}}, True},
    TestID -> "Measures a fraction as an opaque box and allows unavoidable overflow"
]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure["WolframInstitute`LongName"], lines},
        lines = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 78];
        {AnyTrue[lines, #["endDecorationId"] === "continuation" &], StringJoin[layoutTestText[ir, #] & /@ lines]}
    ],
    {True, "WolframInstitute`LongName"},
    TestID -> "Emergency continuations retain the whole source token"
]

VerificationTest[
    Module[{ir = WolframLanguageBreakStructure[RowBox[{"f","[",RowBox[{"a",",","b",",","c"}],"]"}]], measured, wide, narrow},
        measured = layoutTestMeasure[ir["measureItems"]];
        wide = WolframLanguageLineLayout[ir, measured, PageWidth -> 200];
        narrow = WolframLanguageLineLayout[ir, measured, PageWidth -> 30];
        {Length[wide], Length[narrow] > Length[wide],
            WolframLanguageLineLayout[{ir, ir}, {measured, measured}, PageWidth -> 30] === {narrow, narrow},
            ImportString[ExportString[ir, "RawJSON"], "RawJSON"]["version"]}
    ],
    {1, True, True, 1},
    TestID -> "Resize reuses measurements and the batch result equals its single-cell results"
]

VerificationTest[
    Module[{box, ir, lines},
        box = Wolfram`Parser`Languages`WolframLanguage`WolframLanguageBoxes["f[alpha,\n  beta (* comment *)\n]"];
        ir = WolframLanguageBreakStructure[box];
        lines = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 400];
        {layoutTestText[ir, #] & /@ lines, #["indent"] & /@ lines}
    ],
    {{"f[alpha,", "  beta (* comment *)", "]"}, {0., 0., 0.}},
    TestID -> "Matches the explicit W15 comment and hard-newline probe, with only authored space"
]

VerificationTest[
    Module[{ir},
        ir = WolframLanguageBreakStructure[RowBox[{"expr", "/.", RowBox[{"{", RowBox[{"alpha", ",", "beta"}], "}"}]}]];
        (#["depth"] & /@ Select[ir["breaks"], #["kind"] === "Comma" &])
    ],
    {2},
    TestID -> "A nested operator operand inherits the continuation level before its own braces"
]

VerificationTest[
    Module[{sources, depths},
        sources = {
            "firstLongOperand + secondLongOperand + thirdLongOperand",
            "(firstLongOperand + secondLongOperand + thirdLongOperand)&",
            "(firstLongOperand + secondLongOperand + thirdLongOperand)[argument]",
            "(firstLongFunction @* secondLongFunction /* thirdLongFunction &)[argument]"
        };
        depths[source_] := With[{ir = WolframLanguageBreakStructure[
            Wolfram`Parser`Languages`WolframLanguage`WolframLanguageBoxes[source]]},
            #["depth"] & /@ Select[ir["breaks"], #["kind"] === "Operator" &]];
        depths /@ sources
    ],
    {{1, 1}, {3, 3}, {3, 3}, {5, 4}},
    TestID -> "Pure functions and computed heads inherit the W15 continuation levels"
]

VerificationTest[
    Module[{ir, compact, wrapped},
        ir = WolframLanguageBreakStructure[Wolfram`Parser`Languages`WolframLanguage`WolframLanguageBoxes[
            "Module[{alphaLongName,betaLongName,gammaLongName},a=1;b=2;c=3]"]];
        compact = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 500];
        wrapped = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 200];
        {Length[compact], Count[(#["kind"] & /@ wrapped), "Semicolon"]}
    ],
    {1, 2},
    TestID -> "Only a wrapped compound favors ending lines at its statement separators"
]

VerificationTest[
    Module[{ir, lines},
        ir = WolframLanguageBreakStructure[Wolfram`Parser`Languages`WolframLanguage`WolframLanguageBoxes[
            "a=firstLongValue;b=secondLongValue;c=thirdLongValue; "]];
        lines = WolframLanguageLineLayout[ir, layoutTestMeasure, PageWidth -> 145];
        {Length[lines], Last[lines]["kind"], layoutTestText[ir, Last[lines]]}
    ],
    {3, "End", "c=thirdLongValue;"},
    TestID -> "A trailing semicolon and spacing do not add an empty visual line"
]
