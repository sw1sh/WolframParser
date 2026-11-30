(* ::Package:: *)

(* Width-independent syntax and measured visual lines for Wolfram Language boxes. *)
BeginPackage["Wolfram`Parser`Languages`WolframLanguageLayout`"]

WolframLanguageBreakStructure::usage =
    "WolframLanguageBreakStructure[boxes, opts] describes the runs and possible line breaks of BoxData or its contents without measuring them."
WolframLanguageLineLayout::usage =
    "WolframLanguageLineLayout[structure, measure, PageWidth -> width] lays out measured visual lines. measure is an association of advances by measure ID, or a function that takes the list of measurement requests and returns that association. WolframLanguageLineLayout[{structure1, ...}, {measure1, ...}, PageWidth -> width] lays out a batch of cells."

Begin["`Private`"]

Needs["Wolfram`Parser`"]

Options[WolframLanguageBreakStructure] = {
    "CellStyle" -> "Input", AutoIndent -> Automatic, AutoSpacing -> Automatic,
    AutoMultiplicationSymbol -> Automatic, LineIndent -> Automatic,
    LineIndentMaxFraction -> Automatic, LineBreakWithin -> Automatic,
    LinebreakAdjustments -> Automatic, NumberMultiplier -> Automatic
};
Options[WolframLanguageLineLayout] = {PageWidth -> Infinity};

$continuation = "\[Continuation]";
$invisibleTimes = "\[InvisibleTimes]";
$wireOptions = {"CellStyle", "AutoIndent", "AutoSpacing", "AutoMultiplicationSymbol", "LineIndent",
    "LineIndentMaxFraction", "LineBreakWithin", "LinebreakAdjustments", "NumberMultiplier"};

nonnegativeQ[value_] := MatchQ[value, _Integer | _Rational | _Real] && value >= 0
positiveQ[value_] := nonnegativeQ[value] && value > 0
booleanQ[value_] := value === True || value === False
failed[tag_, data_:<||>] := Failure[tag, data]

resolvedOptions[values_List] := Module[{style = First[values], defaults, result},
    defaults = {style, True, style =!= "Code", {"Functions", "LineBreaks", "Numbers"},
        If[style === "Code", 0, 1], 0.5, style =!= "Code",
        If[style === "Input", {0.85, 2, 10, 0, 1}, {0.85, 2, 12, 1, 1}], "\[Times]"};
    result = MapThread[If[#1 === Automatic, #2, #1] &, {values, defaults}];
    If[!StringQ[style] || !AllTrue[result[[{2, 3, 7}]], booleanQ] ||
        !ListQ[result[[4]]] || !AllTrue[result[[4]], StringQ] ||
        !nonnegativeQ[result[[5]]] || !nonnegativeQ[result[[6]]] || result[[6]] > 1 ||
        !MatchQ[result[[8]], {_, _, _, _, _}] || !AllTrue[result[[8]], nonnegativeQ] ||
        result[[8, 1]] > 1 || !StringQ[result[[9]]],
        failed["LayoutOptions"], AssociationThread[$wireOptions, result /. value_Rational :> N[value]]
    ]
]

(* Keep operator roles and binding powers in the parser's syntax tables. The groups below
   describe display kinds; an ASCII operator's display character may differ from its token. *)
operatorRows[] := operatorRows[] = Module[{specs, spellings, precedence, long},
    specs = Wolfram`Parser`Languages`WolframLanguage`Private`$syntaxOperators;
    precedence = Wolfram`Parser`Languages`WolframLanguage`Private`$codeParserPrecedence;
    long = Wolfram`Parser`Languages`WolframLanguage`Private`$longNameTable;
    spellings = Flatten[Function[spec,
        With[{row = {spec["Form"], spec["Head"], Lookup[precedence, spec["Level"], 0]}},
            (# -> row) & /@ Wolfram`Parser`Languages`WolframLanguage`Private`spellings[spec["Spelling"]]
        ]] /@ specs, 1];
    Join[
        GroupBy[Flatten[Table[
            Function[row, Lookup[long["Characters"], row[[1]], row[[1]]] ->
                {form, ToString[row[[3]], InputForm], row[[4]]}] /@ long[form],
            {form, {"Infix", "Prefix", "Postfix"}}], 1], First -> Last],
        GroupBy[spellings, First -> Last]
    ]
]
operator[token_String, afterOperand_] := Module[{rows = Lookup[operatorRows[], token, {}]},
    SelectFirst[rows, If[afterOperand, #[[1]] =!= "Prefix", #[[1]] === "Prefix"] &, None]
]
operator[_, _] := None

continuationScopeQ[children_] := Module[{significant = Select[children, !triviaQ[#] &]},
    (* A postfix pure function owns its body, just as an infix operator owns its
       compound operands. Other postfix operators do not open such a scope. *)
    MatchQ[significant, {_RowBox, tail_ /; MatchQ[operator[tail, True], {"Postfix", "Function", _}]}] ||
        (Length[significant] > 2 && AnyTrue[significant[[2 ;; -2]],
            Function[token, With[{info = operator[token, True]},
                ListQ[info] && MemberQ[{"Infix", "InfixL", "InfixN", "InfixR", "Ternary", "TagSet", "Span", "Put"}, info[[1]]] &&
                    !MemberQ[$tightOperators, info[[2]]]
            ]]
        ])
]

$openers = {"[", "[[", "(", "{", "<|", "\[LeftAssociation]", "\[LeftDoubleBracket]", "\[LeftAngleBracket]"};
$closers = {"]", "]]", ")", "}", "|>", "\[RightAssociation]", "\[RightDoubleBracket]", "\[RightAngleBracket]"};
$displayOperators = <|"->" -> "\[Rule]", ":>" -> "\[RuleDelayed]", "<|" -> "\[LeftAssociation]",
    "|>" -> "\[RightAssociation]", "!=" -> "\[NotEqual]", "<=" -> "\[LessEqual]",
    ">=" -> "\[GreaterEqual]", "==" -> "\[Equal]"|>;
$tightOperators = {"Power", "PatternTest", "Pattern", "Optional", "Factorial", "Factorial2"};
$layoutSpace = {" ", "\t", "\[InvisibleSpace]"};

newlineQ[text_String] := MemberQ[{"\n", "\r", "\r\n", "\[IndentingNewLine]"}, text]
newlineQ[_] := False
spaceQ[text_String] := AllTrue[Characters[text], MemberQ[$layoutSpace, #] &]
spaceQ[_] := False
commentQ[RowBox[{"(*", ___}]] := True
commentQ[_] := False
triviaQ[box_] := spaceQ[box] || newlineQ[box] || commentQ[box]
digitStringQ[text_String] := text =!= "" && AllTrue[ToCharacterCode[text], 48 <= # <= 57 &]
symbolBoxQ[text_String] := StringLength[text] > 0 && With[{first = StringTake[text, 1]},
    LetterQ[first] || MemberQ[{"$", "%"}, first]
]
symbolBoxQ[_] := False
numericHeadQ[head_String] := With[{name = If[StringContainsQ[head, "`"], head, "System`" <> head]},
    StringStartsQ[name, "System`"] && NameQ[name] && MemberQ[Attributes[name], NumericFunction]
]
numericHeadQ[_] := False
nonNumericCallQ[RowBox[{head_, "[", ___, "]"}]] := !MemberQ[$openers, head] && !numericHeadQ[head]
nonNumericCallQ[_] := False
numberBoxQ[text_String] := StringLength[text] > 0 &&
    (DigitQ[StringTake[text, 1]] || (StringLength[text] > 1 && StringStartsQ[text, "."] && DigitQ[StringTake[text, {2}]]))
numberBoxQ[_FractionBox] := True
numberBoxQ[_] := False

(* A browser can resolve styling or measure an opaque box by walking its original boxPath.
   All positions on the wire index children and Unicode characters from zero. *)
WolframLanguageBreakStructure[boxes_, OptionsPattern[]] := Module[{options},
    options = resolvedOptions[{OptionValue["CellStyle"], OptionValue[AutoIndent], OptionValue[AutoSpacing],
        OptionValue[AutoMultiplicationSymbol], OptionValue[LineIndent], OptionValue[LineIndentMaxFraction],
        OptionValue[LineBreakWithin], OptionValue[LinebreakAdjustments], OptionValue[NumberMultiplier]}];
    If[FailureQ[options], options, structure[boxes, options]]
]

structure[boxes_, options_] := Module[
    {run = 0, treeDepth = 0, makeRun, gap, addBreak, walk, leaf, row, product, collected, runs, breaks, decorations,
        auto = options["AutoSpacing"], soft = options["LineBreakWithin"], times = options["AutoMultiplicationSymbol"]},
    makeRun[kind_, path_, text_, display_, from_, to_, extra_:<||>] := (
        Sow[Join[<|"id" -> run, "boxPath" -> path, "kind" -> kind, "text" -> text,
            "display" -> display, "offsetRange" -> {from, to}, "measureId" -> "r" <> IntegerString[run]|>, extra], "Runs"];
        run++
    );
    gap[path_, em_] := makeRun["Gap", path, "", "", 0, 0, <|"em" -> em|>];
    addBreak[kind_, depth_, precedence_:0, first_:Null, last_:Null] :=
        If[soft || kind === "Hard",
            Sow[<|"at" -> run, "kind" -> kind, "depth" -> depth, "precedence" -> precedence,
                "treeDepth" -> treeDepth, "startDecorationId" -> first, "endDecorationId" -> last|>, "Breaks"]
        ];

    (* Split text only at display-measurable boundaries. A long numeric run groups digits from
       the right. The original source spans and the display grouping are independent. *)
    leaf[text_String, path_, depth_, kind_] := Module[{chars, parts, position = 0, next, length},
        length = StringLength[text];
        If[length === 0, Return[]];
        If[!soft || kind =!= "Text" || length < 2,
            makeRun[kind, path, text, Lookup[$displayOperators, text, text], 0, length];
            Return[]
        ];
        chars = Characters[text];
        parts = If[length >= 7 && digitStringQ[text],
            Reverse[Reverse /@ Partition[Reverse[chars], UpTo[3]]],
            If[LetterQ[First[chars]] || DigitQ[First[chars]] || First[chars] === "\"" || First[chars] === "$",
                List /@ chars, {chars}]
        ];
        Do[
            next = position + Length[part];
            makeRun[kind, path, StringJoin[part], StringJoin[part], position, next];
            If[next < length,
                If[Length[part] > 1 || length >= 7 && digitStringQ[text],
                    gap[path, 0.15];
                    addBreak["Emergency", depth + 2, 0, Null, "continuation"],
                    If[First[chars] === "\"" && spaceQ[StringJoin[part]],
                        addBreak["Word", depth + 3],
                        addBreak["Emergency", depth + If[First[chars] === "\"", 4, 2], 0, Null, "continuation"]
                    ]
                ]
            ];
            position = next,
            {part, parts}
        ]
    ];

    product[left_, right_, path_, depth_, priorSpace_] := Module[{show},
        show = MemberQ[times, "Numbers"] && numberBoxQ[left] && numberBoxQ[right] ||
            MemberQ[times, "Functions"] && nonNumericCallQ[left] && nonNumericCallQ[right] ||
            MemberQ[times, "Symbols"] && symbolBoxQ[left] && symbolBoxQ[right];
        If[show,
            makeRun["Multiplication", path, "", options["NumberMultiplier"], 0, 0],
            If[auto && !priorSpace, gap[path, 0.263]]
        ];
        addBreak["ImplicitTimes", depth + 1, 108]
    ];

    (* Each row carries the parser's operator grouping. The bracket walk handles a call or
       delimiter group in that row. Adjacent operands in the same row are implicit multiplication
       only where there is no intervening operator, hard break, or call opener. *)
    row[children_, path_, base_, inComment_] := Module[
        {depth = base, previous = None, pending = "None", hasSpace = False, childPath, child,
            info, role, name, precedence, spacing, i, afterOperand, following, breakMarker,
            comment = inComment || MatchQ[children, {"(*", ___}], scope, nestedDepth},
        scope = !comment && continuationScopeQ[children];
        Do[
            child = children[[i]];
            childPath = Append[path, i - 1];
            afterOperand = pending === "Operand";
            Which[
                newlineQ[child],
                    following = FirstCase[Drop[children, i], item_ /; !triviaQ[item], None];
                    breakMarker = If[!comment && afterOperand && depth > 0 && following =!= None &&
                        !MemberQ[Join[$closers, {",", ";", "[", "[["}], following] &&
                        operator[following, True] === None && MemberQ[times, "LineBreaks"], "multiply", Null];
                    makeRun["HardBreak", childPath, child, "", 0, StringLength[child]];
                    addBreak["Hard", 0, 0, breakMarker];
                    hasSpace = True;
                    pending = "None",
                spaceQ[child],
                    If[child =!= "", makeRun["Whitespace", childPath, child, child, 0, StringLength[child]]];
                    hasSpace = True;
                    If[comment, addBreak["Word", depth]],
                commentQ[child],
                    walk[child, childPath, depth, True],
                MemberQ[$openers, child],
                    If[afterOperand && !MemberQ[{"[", "[[", "\[LeftDoubleBracket]"}, child] && !comment,
                        product[previous, child, childPath, depth, hasSpace]];
                    leaf[child, childPath, depth, "Open"];
                    depth++;
                    addBreak["Open", depth];
                    pending = "Open";
                    hasSpace = False,
                MemberQ[$closers, child],
                    depth = Max[base, depth - 1];
                    leaf[child, childPath, depth, "Close"];
                    pending = "Operand";
                    previous = child;
                    hasSpace = False,
                MemberQ[{",", ";"}, child],
                    leaf[child, childPath, depth, "Operator"];
                    addBreak[If[child === ",", "Comma", "Semicolon"], depth];
                    If[auto && (i === Length[children] || !spaceQ[children[[i + 1]]]), gap[childPath, 0.36]];
                    pending = "Operator";
                    hasSpace = False,
                child === $invisibleTimes,
                    makeRun["Whitespace", childPath, child, "", 0, StringLength[child], <|"em" -> If[auto, 0.263, 0.]|>];
                    addBreak["ImplicitTimes", depth + 1, 108];
                    pending = "Operator";
                    hasSpace = False,
                !comment && (info = operator[child, afterOperand]) =!= None,
                    {role, name, precedence} = info;
                    spacing = Which[MemberQ[{"Plus", "Subtract"}, name], 0.24,
                        MemberQ[{"Rule", "RuleDelayed"}, name], 0.3,
                        MemberQ[$tightOperators, name], 0.,
                        True, 0.25];
                    If[auto && role =!= "Prefix" && spacing > 0 && !hasSpace, gap[childPath, spacing]];
                    leaf[child, childPath, depth, "Operator"];
                    If[role =!= "Prefix" && role =!= "Postfix",
                        If[!MemberQ[$tightOperators, name], addBreak["Operator", depth + 1, precedence]];
                        If[auto && spacing > 0 && (i === Length[children] || !spaceQ[children[[i + 1]]]), gap[childPath, spacing]]
                    ];
                    pending = If[role === "Postfix", "Operand", "Operator"];
                    hasSpace = False,
                True,
                    If[afterOperand && !comment, product[previous, child, childPath, depth, hasSpace]];
                    nestedDepth = depth;
                    If[!comment && MatchQ[child, _RowBox],
                        (* A compound expression used as the head of a call also opens
                           a continuation scope inside that head. *)
                        following = FirstCase[Drop[children, i], item_ /; !spaceQ[item] && !commentQ[item], None];
                        nestedDepth += Boole[scope] + Boole[following === "["]
                    ];
                    walk[child, childPath, nestedDepth, comment];
                    pending = "Operand";
                    previous = child;
                    hasSpace = False
            ],
            {i, Length[children]}
        ]
    ];
    walk[BoxData[inside_], path_, depth_, comment_] := walk[inside, Append[path, 0], depth, comment];
    walk[RowBox[children_List], path_, depth_, comment_] :=
        Block[{treeDepth = treeDepth + 1}, row[children, path, depth, comment]];
    walk[text_String, path_, depth_, comment_] :=
        If[newlineQ[text],
            makeRun["HardBreak", path, text, "", 0, StringLength[text]];
            addBreak["Hard", 0],
            leaf[text, path, depth, "Text"]
        ];
    walk[_, path_, _, _] := makeRun["Box", path, "", "", 0, 0];

    collected = Association[Last[Reap[walk[boxes, {}, 0, False], _, Rule]]];
    runs = Lookup[collected, "Runs", {}];
    breaks = Lookup[collected, "Breaks", {}];
    decorations = {
        <|"id" -> "em", "kind" -> "Em"|>,
        <|"id" -> "continuation", "kind" -> "Decoration", "text" -> $continuation|>,
        <|"id" -> "multiply", "kind" -> "Decoration", "text" -> options["NumberMultiplier"]|>
    };
    <|"version" -> 1, "options" -> options, "runs" -> runs, "breaks" -> breaks, "measureItems" ->
        Join[decorations, Function[item, Join[<|"id" -> item["measureId"], "runId" -> item["id"]|>,
            KeyTake[item, {"kind", "boxPath", "offsetRange", "em"}], <|"text" -> item["display"]|>]] /@ runs]|>
]

(* Measure once per cell revision. An association uses the measurement IDs on the wire; the
   measure function receives all requests in one invocation. A shared measure function is also
   accepted by the batch overload when it can measure every cell's box paths. *)
WolframLanguageLineLayout[cells_List, measures_List, opts : OptionsPattern[]] :=
    If[Length[cells] === Length[measures],
        MapThread[WolframLanguageLineLayout[#1, #2, opts] &, {cells, measures}],
        failed["LayoutBatchLength"]
    ]
WolframLanguageLineLayout[cells_List, measure_, opts : OptionsPattern[]] :=
    (WolframLanguageLineLayout[#, measure, opts] & /@ cells)
WolframLanguageLineLayout[ir_Association, measure_, OptionsPattern[]] := Module[
    {width = OptionValue[PageWidth], data},
    If[ir["version"] =!= 1, Return[failed["LayoutVersion"]]];
    If[!AssociationQ[ir["options"]] || !AllTrue[Lookup[ir, {"runs", "breaks", "measureItems"}], ListQ],
        Return[failed["LayoutStructure"]]
    ];
    If[width =!= Infinity && !positiveQ[width], Return[failed["LayoutPageWidth"]]];
    data = If[AssociationQ[measure], measure, measure[ir["measureItems"]]];
    If[FailureQ[data], Return[data]];
    If[!AssociationQ[data], Return[failed["LayoutMeasurements"]]];
    measuredLayout[ir, data, width]
]

advance[item_, measurements_, em_] := Which[
    item["kind"] === "HardBreak", 0.,
    KeyExistsQ[item, "em"], Lookup[measurements, item["measureId"], item["em"] em],
    True, Lookup[measurements, item["measureId"], Missing["Advance", item["measureId"]]]
]
breakRank[kind_] := Lookup[<|"Hard" -> 0, "Semicolon" -> 1, "Comma" -> 2, "Operator" -> 3,
    "Word" -> 4, "Open" -> 5, "ImplicitTimes" -> 6, "Emergency" -> 7|>, kind, 8]

measuredLayout[ir_, measurements_, page_, allowEveryEmergency_:False] := Module[
    {runs = ir["runs"], options = ir["options"], em, advances, kinds, n, prefix, breaks, count, trimLeft,
        trimRight, positions, types, from, to, indentation, indentEm, endWidth, startWidth,
        depth, treeDepth, precedence, penalties, hardStart, hardEnd, start, stop, costs, next, lines, index, lineTo, lineWidth,
        optimal, ragged, nesting, previous, lineCost, maxIndent, step, k, i, j, scores,
        overflowScale, decorationWidth, line, edgeWidth, end, atomWidth, candidates, filtered,
        lastCandidate, last, target, successors, lineWidths, excess, weights, trimStart, trimEnd, wholeWidth,
        fitPenalty, finalFitWeight, semicolonCounts, sectionStart, statementCost,
        commaGroups, commaRow, group, nestingCost},
    em = Lookup[measurements, "em", Missing["Em"]];
    If[!positiveQ[em], Return[failed["LayoutEm"]]];
    advances = advance[#, measurements, em] & /@ runs;
    If[!AllTrue[advances, nonnegativeQ],
        Return[failed["LayoutAdvance", <|"measureId" -> runs[[First[FirstPosition[advances, value_ /; !nonnegativeQ[value]]]]]["measureId"]|>]]
    ];
    n = Length[runs];
    kinds = (#["kind"] & /@ runs);
    prefix = Prepend[Accumulate[N[advances]], 0.];
    trimLeft = Range[0, n];
    trimRight = Range[0, n];
    Do[
        If[MemberQ[{"Whitespace", "Gap", "HardBreak"}, kinds[[k]]], trimRight[[k + 1]] = trimRight[[k]]],
        {k, n}
    ];
    Do[
        If[MemberQ[{"Whitespace", "Gap", "HardBreak"}, kinds[[k]]], trimLeft[[k]] = trimLeft[[k + 1]]],
        {k, n, 1, -1}
    ];
    step = (0.600 options["LineIndent"] + 0.0534) em;
    maxIndent = If[page === Infinity, Infinity, Floor[options["LineIndentMaxFraction"] page / step]];

    end = <|"at" -> n, "kind" -> "End", "depth" -> 0, "treeDepth" -> 0, "precedence" -> 0,
        "startDecorationId" -> Null, "endDecorationId" -> Null|>;
    (* A last visible separator can have spacing after it. Only an authored
       hard break can create an empty final line. *)
    candidates = Select[ir["breaks"], #["kind"] === "Hard" ||
        (page =!= Infinity && trimRight[[#["at"] + 1]] < Last[trimRight]) &];
    If[!allowEveryEmergency && page =!= Infinity,
        (* The ordinary solve keeps short lexical atoms whole. Retain the internal boundaries
           of atoms close to the available width, and retry with all boundaries on overflow. *)
        atomWidth = Flatten[Function[group,
            ConstantArray[prefix[[Last[group] + 1]] - prefix[[First[group]]], Length[group]]
        ] /@ SplitBy[Range[n], runs[[#]]["boxPath"] &]];
        filtered = Select[candidates, #["kind"] =!= "Emergency" ||
            atomWidth[[#["at"]]] + Min[#["depth"], maxIndent] step + 2 em > page &],
        filtered = candidates
    ];
    breaks = Join[{Join[end, <|"at" -> 0, "kind" -> "Start"|>]},
        First /@ GatherBy[SortBy[filtered,
            {#["at"], breakRank[#["kind"]]} &], #["at"] &], {end}];
    count = Length[breaks];
    positions = (#["at"] & /@ breaks);
    types = (#["kind"] & /@ breaks);
    depth = (#["depth"] & /@ breaks);
    treeDepth = (#["treeDepth"] & /@ breaks);
    precedence = (#["precedence"] & /@ breaks);
    from = MapThread[If[#2 === "Hard" || #2 === "Start", #1, trimLeft[[#1 + 1]]] &, {positions, types}];
    to = trimRight[[positions + 1]];
    trimStart = prefix[[from + 1]];
    trimEnd = prefix[[to + 1]];
    indentation = If[TrueQ[options["AutoIndent"]], step (Min[#, maxIndent] & /@ depth), ConstantArray[0., count]];
    indentEm = indentation / em;
    decorationWidth[id_] := If[id === Null, 0., Lookup[measurements, id, Missing["Advance", id]]];
    startWidth = decorationWidth[#["startDecorationId"]] & /@ breaks;
    endWidth = decorationWidth[#["endDecorationId"]] & /@ breaks;
    If[!AllTrue[Join[startWidth, endWidth], nonnegativeQ], Return[failed["LayoutDecorationAdvance"]]];

    {optimal, ragged, nesting, previous, lineCost} = options["LinebreakAdjustments"];
    (* W15 tolerates short lines between structural boundaries more readily than crowded
       continuations. Compare with a band about the requested width and keep enough final-line
       weight to avoid leaving a small tail after otherwise similar breaks. *)
    ragged *= 0.5;
    lineCost *= 0.5;
    previous *= 8.;
    finalFitWeight = 1.8 ragged;
    fitPenalty[ratio_] := Clip[ratio - optimal - 0.07, {0., Infinity}]^2 +
        0.3 Clip[optimal - ratio - 0.07, {0., Infinity}]^2;
    penalties = Table[If[MemberQ[{"Start", "End", "Hard"}, types[[k]]], 0.,
        0.060 treeDepth[[k]] + 0.048 depth[[k]] +
            Switch[types[[k]],
                "Comma" | "Semicolon", 0.,
                "Word", 0.10,
                "Operator", 0.05 + 0.0007 precedence[[k]],
                "Open", 0.15,
                "ImplicitTimes", 0.28,
                "Emergency", 16.
            ]
    ], {k, count}];
    hardEnd = ConstantArray[count, count];
    stop = count;
    Do[hardEnd[[k]] = stop; If[types[[k]] === "Hard", stop = k], {k, count, 1, -1}];
    hardStart = ConstantArray[1, count];
    start = 1;
    Do[If[types[[k]] === "Hard", start = k]; hardStart[[k]] = start, {k, count}];
    semicolonCounts = Prepend[Accumulate[Boole[# === "Semicolon"] & /@ types], 0];
    commaRow = ConstantArray[0, count];
    commaGroups = GatherBy[Flatten[Position[types, "Comma", {1}]],
        {Most[runs[[positions[[#]]]]["boxPath"]], depth[[#]]} &];
    Do[
        group = commaGroups[[k]];
        commaRow[[group]] = ConstantArray[k, Length[group]],
        {k, Length[commaGroups]}
    ];
    costs = ConstantArray[0., count];
    next = ConstantArray[count, count];
    edgeWidth[a_, b_] := Max[0., trimEnd[[b]] - trimStart[[a]]] + startWidth[[a]] + endWidth[[b]];
    (* One binary search bounds a vector of successor scores by the first bare overflow.
       Keep that edge because an opaque box or a nonbreaking line may exceed PageWidth. *)
    lastCandidate[lo_, hi_, limit_] := Module[{a = lo, b = hi, mid},
        While[a < b,
            mid = Quotient[a + b, 2];
            If[trimEnd[[mid]] > limit, b = mid, a = mid + 1]
        ];
        a
    ];
    If[page === Infinity,
        next = hardEnd,
        wholeWidth = edgeWidth[1, count];
        If[MemberQ[types, "Hard"] || wholeWidth > page ||
            finalFitWeight fitPenalty[wholeWidth / page] > lineCost,
            overflowScale = 1000. / page;
            weights = If[MemberQ[{"End", "Hard"}, #], finalFitWeight, ragged] & /@ types;
            Do[
                target = indentation[[i]] + startWidth[[i]];
                last = lastCandidate[i + 1, hardEnd[[i]], page - target + trimStart[[i]]];
                successors = Range[i + 1, last];
                lineWidths = Clip[trimEnd[[successors]] - trimStart[[i]], {0., Infinity}] + target + endWidth[[successors]];
                excess = Clip[lineWidths - page, {0., Infinity}];
                sectionStart = hardStart[[i]];
                (* Keep compact compounds where they fit. In sections that must wrap,
                   crossing a statement separator costs more than ending the line there. *)
                statementCost = If[edgeWidth[sectionStart, hardEnd[[i]]] > page,
                    4. (semicolonCounts[[successors]] - semicolonCounts[[i + 1]]), 0.];
                nestingCost = (nesting + previous penalties[[i]]) penalties[[successors]];
                (* Continuing along the same argument list adds less nesting than
                   crossing into a different row or opening a deeper group. *)
                If[commaRow[[i]] > 0,
                    nestingCost *= 0.8 + 0.2 Unitize[commaRow[[successors]] - commaRow[[i]]]
                ];
                scores = costs[[successors]] + lineCost + nestingCost +
                    overflowScale excess (1. + excess) + weights[[successors]] fitPenalty[lineWidths / page] + statementCost;
                j = First[Ordering[scores, 1]];
                next[[i]] = successors[[j]];
                costs[[i]] = scores[[j]],
                {i, count - 1, 1, -1}
            ]
        ]
    ];
    index = 1;
    lines = Last[Reap[
        While[index < count,
            j = next[[index]];
            lineTo = Max[from[[index]], to[[j]]];
            lineWidth = edgeWidth[index, j] + indentation[[index]];
            line = <|"from" -> from[[index]], "to" -> lineTo,
                "breakAt" -> positions[[j]], "kind" -> types[[j]], "indentEm" -> indentEm[[index]],
                "indent" -> indentation[[index]], "width" -> lineWidth,
                "overflow" -> (page =!= Infinity && lineWidth > page),
                "startDecorationId" -> breaks[[index]]["startDecorationId"],
                "endDecorationId" -> breaks[[j]]["endDecorationId"]|>;
            Sow[line];
            index = j
        ]
    ]];
    lines = First[lines];
    If[Length[filtered] < Length[candidates] && AnyTrue[lines, #["overflow"] &],
        measuredLayout[ir, measurements, page, True],
        lines
    ]
]

End[]
EndPackage[]
