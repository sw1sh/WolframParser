(* ::Package:: *)

(* :Title: WolframLanguage.wl - the Wolfram Language, read by a grammar of its own *)
(* :Context: Wolfram`Parser`Languages`WolframLanguage` *)
(* :Author: Nikolay Murzin, Claude (Anthropic) *)
(* :Summary:
	InputForm Wolfram Language - the text of a .wl or .m package - in one
	grammar over an algebra, run two ways:

		WolframLanguageAST["f[x_] := x^2"]  -> standard AST (CallNode/InfixNode/BinaryNode/LeafNode ...)
		WolframLanguageHeld["f[x_] := x^2"] -> {HoldComplete[f[x_] := x^2]}

	WolframLanguageHeld gives what ImportString[code, {"WL", "HeldExpressions"}]
	gives: each top-level expression, held. Outside brackets a newline ends an
	expression wherever the expression could end; comments are whitespace.

	The operators, their precedences and their forms are those of the
	language's syntax, WolframLanguage.ebnf, as WolframLanguageSyntax.wl
	records its declarations; the binding powers are CodeParser's published
	precedences (Resources/Generated/Precedence.wl of the CodeParser paclet,
	MIT), and the levels of the ParseOperatorTable are generated from them. Flat operators
	(a + b - c, a < b <= c, a.b.c) are its "InfixN" chains and a ~f~ b its
	"Ternary". The forms whose operands are optional or are not expressions
	(a ;; b, a; b;, t /: lhs = rhs, a::tag, x >> file) are postfix operators
	whose own parser reads those operands from tables of the tighter levels.

		WolframLanguageConcrete["f[x_] := x^2"] -> the concrete syntax tree
			CodeParser`CodeConcreteParse gives, in CodeParser's own nodes

	The concrete tree keeps every character, so it has a parser of its own,
	built of the same tokens and precedences: each value it reads carries the
	trivia after it, which the node around it takes, and its node builders
	are CodeParser's.
*)

BeginPackage["Wolfram`Parser`Languages`WolframLanguage`", {"Wolfram`Parser`"}]

WolframLanguageAST::usage      = "WolframLanguageAST[\"code\"] parses Wolfram Language source to a standard AST: a ContainerNode of its top-level expressions, of CallNode / InfixNode / BinaryNode / PrefixNode / PostfixNode / TernaryNode / GroupNode / LeafNode, each operator named by the head it stands for (\"Plus\", \"SetDelayed\", ...)."
WolframLanguageHeld::usage     = "WolframLanguageHeld[\"code\"] parses Wolfram Language source to the list of its top-level expressions, each in HoldComplete, as ImportString[code, {\"WL\", \"HeldExpressions\"}] gives them."
WolframLanguageHeldNext::usage = "WolframLanguageHeldNext[\"code\", pos] reads the statement of code whose line begins at pos, 1 or the position the call before gave, as the kernel's ToExpression reads its statements one at a time: {HoldComplete[statement], next, <|\"Warnings\" -> warnings|>}, next where the line of the next one begins, warnings the syntax warnings the kernel gives as it reads the statement, the names of the statement made only now; HoldComplete[Null] for a line end with no statement before it; {Failure[...], pos} where the statement cannot be read, its warnings under its \"Warnings\" key; EndOfFile past the last."
WolframLanguageProgram::usage  = "WolframLanguageProgram[\"code\"] gives the program the compiled reader makes of code, where code reads whole with no syntax warning: {codes, prog, parts}, the character codes of code without its line continuations, the instructions of all its statements, {status, n, then n instructions of three integers}, and {0, leaves, rows, then each leaf's kind, its mark, its first character and the character after its last, then a row for each part WolframLanguageHeldNext reads of code, {first instruction, last, first leaf, last} for a statement and {0, 0, 0, 0} for a Null}, packed arrays of integers; None for any other code."
WolframLanguageSyntaxQ::usage  = "WolframLanguageSyntaxQ[\"code\"] gives True where code is Wolfram Language source the kernel's reader reads without a syntax error, as SyntaxQ does, and False where it does not, by the lexer and the parser alone: no expression is built and no name made, but for a statement only the grammar reads."
WolframLanguageSyntaxLength::usage = "WolframLanguageSyntaxLength[\"code\"] gives the number of characters from the start of code that read as Wolfram Language, as SyntaxLength does: the length of code where it all reads, the characters before the place where reading stops, and a number past the length of code where code ends before its expression does, by the lexer and the parser alone."
WolframLanguageGrammar::usage  = "WolframLanguageGrammar[alg] builds the Wolfram Language parser over the algebra alg, an Association with the keys of ASTAlgebra; the parser gives the list of the top-level expressions."
WolframLanguageConcrete::usage = "WolframLanguageConcrete[\"code\"] parses Wolfram Language source to its concrete syntax tree, as CodeParser`CodeConcreteParse gives it: a ContainerNode of the top-level expressions and the whitespace, newlines and comments around them, in CodeParser's own nodes, every character of the source in a leaf. Source that is not Wolfram Language reads as CodeParser reads it, into its error nodes: nothing fails."
WolframLanguageBoxes::usage    = "WolframLanguageBoxes[\"code\"] gives the boxes Wolfram 15's front end makes of code typed in an input cell, as it answers FrontEnd`ReparseBoxStructurePacket[code]: each token a string, its long names their characters, each node of the concrete syntax tree a RowBox, whitespace, newlines and comments in their places."
LinearBoxes::usage             ="LinearBoxes[boxes] stands for the linear syntax \\!\\(...\\) in what WolframLanguageHeld and WolframLanguageHeldNext read, boxes the boxes of its \\(...\\), where the kernel's reader gives the expression ToExpression[boxes, StandardForm, HoldComplete] holds, its inputs one compound expression; LinearBoxes[failure] stands for a group, \\(...\\) or \\!\\(...\\), whose text is no linear syntax, failure the Failure that says where in the group reading stops."
WolframLanguageSemantic::usage = "WolframLanguageSemantic is the algebra that builds each expression held: its builders give <|\"Expr\" -> HoldComplete[expr], \"Literal\" -> .., \"Chain\" -> ..|>, the flags telling a number literal and a product, into which a minus folds."

Begin["`Private`"]

(* ::Section:: *)
(*The syntax: WolframLanguage.ebnf*)

(* The declarations of the language's syntax, WolframLanguage.ebnf, which
	dev/freeze-syntax.wls records in WolframLanguageSyntax.wl: each keyword
	with the fields of its declarations, in order. *)
$syntax = Get[FileNameJoin[{DirectoryName[$InputFileName], "WolframLanguageSyntax.wl"}]]

(* the operators, in order, each <|"Spelling", "Level", "Form", "Head",
	"Chain", "Tag"|>: the chain key and CodeParser's tag Missing where the
	operator has none *)
syntaxOperator[{spelling_String, level_String, form_String, head_String, options___String}] := Join[
	<|"Spelling" -> spelling, "Level" -> level, "Form" -> form, "Head" -> head, "Chain" -> Missing[], "Tag" -> Missing[]|>,
	Association[Map[Capitalize[#[[1]]] -> #[[2]] &, Partition[{options}, 2]]]
]
$syntaxOperators = Map[syntaxOperator, $syntax["operator"]]

(* ::Section:: *)
(*Precedence: CodeParser's published table*)

(* The level each operator this grammar reads binds at, under the name
	CodeParser's Resources/Generated/Precedence.wl gives it. A higher value
	binds more tightly. *)
$codeParserPrecedence = Association[Apply[Rule, $syntax["level"], {1}]]

(* specs: {{precedence name, operator spec}, ...}; the levels of those
	binding more tightly than min, tightest first, in the order given *)
levelsAbove[specs_List, min_Integer] :=
	Map[Last, SortBy[
		GatherBy[Select[specs, precedenceValue[First[#]] > min &], precedenceValue[First[#]] &],
		-precedenceValue[#[[1, 1]]] &
	], {2}
	]

(* a precedence given by its name in CodeParser's table, or as its value *)
precedenceValue[name_String] := $codeParserPrecedence[name]
precedenceValue[value_Integer] := value

(* ::Section:: *)
(*Tokens*)

(* Every operator spelt in ASCII. An operator token is the longest one
	there: - is not read where ->, -- or -= is. *)
$operatorSpellings = Catenate[$syntax["token"]]

(* The operators also written as a long name or as its character, read at
	their first use, and those with no ASCII spelling, by name. *)
$longNameOperators := $longNameOperators = Association[Map[First[#] -> Catenate[longNameSpellings /@ Rest[#]] &, $syntax["longname"]]]
$longNameOnlyOperators = Select[$syntax["longname"][[All, 1]], ! MemberQ[$operatorSpellings, #] &]

$operatorLongNames := $operatorLongNames = Select[Flatten[Values[$longNameOperators]], StringStartsQ[#, "\\["] &]
$operatorCharacters := $operatorCharacters = Select[Flatten[Values[$longNameOperators]], StringLength[#] === 1 &]

(* one spelling of an operator, not followed by what would make it a longer
	one of all; one of those cutQ gives True for is none right before a [. The
	held grammar's cut, as a notebook reads it, is an operator that ends in =,
	but those the syntax's %freeform declares: the = and the [ begin free-form
	input. CodeParser has no free-form input, so the concrete grammar cuts none. *)
longest[s_String] := longest[s, $operatorSpellings, freeformCutQ]
longest[s_String, all_List] := longest[s, all, False &]
(* /. right before a digit is / and a number, a/.5 a divided by .5: there /. is no operator, and
	no longer one of / *)
longest["/.", all_List, cutQ_] := ParseAction[ParseLiteral["/."] ~~ ParseNotFollowedBy[ParseCharacter[DigitCharacter]], "/." &]
longest[s_String, all_List, cutQ_] := With[{more = Select[all, StringStartsQ[#, s] && # =!= s &]},
	If[ more === {} && ! cutQ[s],
		ParseLiteral[s],
		ParseAction[ParseLiteral[s] ~~ ParseNotFollowedBy[ParseChoice @@ Join[
			If[cutQ[s], {ParseLiteral["["]}, {}],
			Map[Which[
				cutQ[#],
					ParseLiteral[StringDrop[#, StringLength[s]]] ~~ ParseNotFollowedBy[ParseLiteral["["]],
				# === "/.",
					ParseLiteral[StringDrop[#, StringLength[s]]] ~~ ParseNotFollowedBy[ParseCharacter[DigitCharacter]],
				True,
					ParseLiteral[StringDrop[#, StringLength[s]]]
			] &, more
			]
		]], s &
		]
	]
]

freeformCutQ[s_String] := StringEndsQ[s, "="] && ! MemberQ[Catenate[Lookup[$syntax, "freeform", {}]], s]

(* an operator's spellings: its ASCII one and its long names, or the long
	names alone of one named by its long name *)
spellings[op_String] := If[MemberQ[$longNameOnlyOperators, op], $longNameOperators[op], Prepend[Lookup[$longNameOperators, op, {}], op]]

(* a parser's pieces joined into the text it read *)
text[p_] := ParseAction[p, Function[StringJoin[Cases[Flatten[{##}], _String]]]]

(* A token of the syntax: the parser of its rule's tree, as dev/freeze-syntax.wls compiles it, with
	the rules that refer to themselves it reaches and the classes it takes from the reader, and the
	check the syntax declares for it, if any; its value the text it matched. A class is made at the
	first token that takes it, so a token of none, such as digits, is made before the tables of
	long names are read. *)
syntaxToken[name_String] := syntaxToken[name] = With[{tree = $syntax["tokentrees"][name]},
	With[{rules = KeyTake[$syntax["tokenrules"], reachedTokenRules[tree]]},
		With[{parser = Wolfram`Parser`Private`tokenTreeParser[tree, rules,
				AssociationMap[tokenClassRegex, Union[Cases[{tree, Values[rules]}, {"Class", c_String} :> c, Infinity]]]]},
			Replace[Lookup[$tokenChecks, name, None], {None -> parser, check_ :> ParseCondition[parser, check]}]
		]
	]
]

(* the rules that refer to themselves a tree reaches, and those their trees reach in turn *)
reachedTokenRules[tree_] := FixedPoint[
	Union[#, Cases[Lookup[$syntax["tokenrules"], #], {"Rule", r_String} :> r, Infinity]] &,
	Union[Cases[{tree}, {"Rule", r_String} :> r, Infinity]]
]

(* the checks the syntax declares, by the functions that make them *)
$tokenChecks := $tokenChecks = Association[Map[#[[1]] -> $checkFunctions[#[[2]]] &, Lookup[$syntax, "check", {}]]]
$checkFunctions = <|"base_digits" -> baseDigitsQ, "closed_brackets" -> closedBracketsQ|>

(* The classes the syntax leaves to the reader, as regular expressions: the long names a notebook
	reads as letters; the characters past ASCII it reads as letters, those no operator, bracket,
	whitespace or space has; the long names CodeParser reads as letters, and the characters past
	ASCII it reads as letters, a space among them; the long names that are not CodeParser's, and
	the spellings of those it does not read; and the long names, and their characters, that a
	notebook reads as spaces and as newlines. *)
tokenClassRegex["held_letter_name"] := tokenClassRegex["held_letter_name"] =
	"\\\\\\[(?:" <> StringRiffle[Sort[Select[Keys[$longNames], heldLetterNameQ["\\[" <> # <> "]"] &]], "|"] <> ")\\]"
tokenClassRegex["held_letter_character"] := tokenClassRegex["held_letter_character"] = "[^\\x00-\\x7F" <> StringJoin[codeRegex /@ Select[
	Union[$operatorCharacters, Keys[$nonLetterCharacters], Keys[$spaceCharacters]], First[ToCharacterCode[#]] > 127 &]] <> "]"
tokenClassRegex["concrete_letter_name"] := tokenClassRegex["concrete_letter_name"] =
	"\\\\\\[(?:" <> StringRiffle[Sort[Select[Keys[$longNames], letterNameQ["\\[" <> # <> "]"] &]], "|"] <> ")\\]"
tokenClassRegex["concrete_letter_character"] := tokenClassRegex["concrete_letter_character"] = "[^\\x00-\\x7F" <> StringJoin[codeRegex /@ Select[
	Union[$operatorCharacters, Keys[$nonLetterCharacters]], First[ToCharacterCode[#]] > 127 &]] <> "]"
tokenClassRegex["unknown_long_name"] := tokenClassRegex["unknown_long_name"] =
	"\\\\\\[(?!(?:" <> StringRiffle[Sort[Keys[$longNames]], "|"] <> ")\\])[A-Za-z0-9]+\\]"
tokenClassRegex["unsupported_long_name"] := tokenClassRegex["unsupported_long_name"] = literalsRegex[Catenate[longNameSpellings /@ $longNameTable["Unsupported"]]]
tokenClassRegex["held_space"] := tokenClassRegex["held_space"] = literalsRegex[$heldSpaces]
tokenClassRegex["held_newline"] := tokenClassRegex["held_newline"] = literalsRegex[$heldNewlines]

(* a text as a regular expression of its characters' codes; any of a list of texts, as an atomic
	choice, and none of none *)
codeRegex[s_String] := StringJoin[Map["\\x{" <> IntegerString[#, 16] <> "}" &, ToCharacterCode[s]]]
literalsRegex[{}] := "(?!)"
literalsRegex[texts_List] := "(?>" <> StringRiffle[codeRegex /@ texts, "|"] <> ")"

(* a character past ASCII that is no operator's: a space past ASCII that no long name has, U+2000
	and the rest, is a letter *)
nameCharacterQ[c_String] := First[ToCharacterCode[c]] > 127 && ! MemberQ[$operatorCharacters, c]

(* The tokens the held reader takes, the syntax's rules of their names, which WolframLanguage.ebnf
	gives and syntaxToken makes: a letter past ASCII; a name; digits; a number, its base checked; a
	string; a blank; a slot; an out; what ? and ?? ask about; free-form input; and the file of <<
	and >>, and one whose \[ is not closed. *)
$letter := syntaxToken["letter"]
$name := syntaxToken["name"]
$digits := syntaxToken["digits"]
$number := syntaxToken["number"]
$string := syntaxToken["string"]
$blank := syntaxToken["blank"]
$slot := syntaxToken["slot"]
$out := syntaxToken["out"]
$informationName := syntaxToken["information_name"]
$freeform := syntaxToken["freeform"]
$file := syntaxToken["file"]
$unterminatedFile := syntaxToken["unterminated_file"]

(* whether the file after >> closes its brackets, as a notebook reads x >> b[c: a string's are its
	characters *)
closedBracketsQ[s_String] := StringStartsQ[s, "\""] || StringCount[s, "["] <= StringCount[s, "]"]

(* whether a number's text has a base of 2 to 36, if any, and only digits of its base after it *)
baseDigitsQ[s_String] := StringFreeQ[s, "^^"] || With[{parts = StringSplit[s, "^^", 2]},
	With[{base = FromDigits[parts[[1]]], digits = ToLowerCase[First[StringCases[parts[[2]], StartOfString ~~ d : RegularExpression["[0-9a-zA-Z.]*"] :> d], ""]]},
		2 <= base <= 36 && AllTrue[ToCharacterCode[StringDelete[digits, "."]], If[# <= 57, # - 48, # - 87] < base &]
	]
]

numberKind[s_String] := If[StringFreeQ[s, "." | "`"], "Integer", "Real"]

(* ::Section:: *)
(*The grammar, parameterised over an algebra*)

(* Outside brackets, the whitespace after an operand or a postfix operator
	stops at a newline, which ends the expression if it can end there;
	after an infix or prefix operator, inside brackets and between
	expressions it takes newlines too. *)
WolframLanguageGrammar[alg_] := grammar[alg]["Program"]

(* <|"Program" -> the parser of a whole source, "Statement" -> that of one
	top-level expression and the whitespace after it, "Expression" -> that of
	the expression alone|> *)
grammar[alg_] := Module[{wsLine, wsAll, nested, top, statement},
	wsLine = syntaxToken["line_space"];
	wsAll = syntaxToken["whitespace"];
	nested = RecCell[];
	SetRec[nested, expressionParser[alg, wsAll, wsAll, nested]];
	top = expressionParser[alg, wsLine, wsAll, nested];
	statement = ParseAction[top ~~ wsAll, #1 &];
	<|"Program" -> ParseAction[wsAll ~~ ParseMany[statement], #2 &], "Statement" -> statement, "Expression" -> top|>
]

(* The expression parser whose operands and postfix operators are followed
	by the whitespace ws; brackets hold expressions of nested. *)
expressionParser[alg_, ws_, wsAll_, nested_] := Module[
	{after, operator, postfixOperator, leaf, nullLeaf, symbolLeaf, blankLeaf, patternBlankLeaf, otherUnits, plainUnit, unit, patternUnit,
	blankUnit, colonTaken, inGroup, optionalRight,
	items, comma, call, part, messageName, word, messageOperand, messagePattern, derivative, span, spans, bareSpan, bareSpans, spanStart, compound, tagSet, put,
	binary, prefix, postfix, flat, plus, relation, relationOp, implicit, specs, table, information, dot, setOperator, unset,
	longOperator, longPostfixOperator, longSpecs, longGroups, longCalls, integrals, integrandOperand, divisible,
	patternRight, spanOperand, compoundOperand, tagLeft, tagRight, prefixAhead, prefixedTable, putRight
	},

	after[p_, w_] := ParseAction[p ~~ w, #1 &];
	operator[op_String] := after[ParseChoice @@ (longest /@ spellings[op]), wsAll];
	postfixOperator[op_String] := after[longest[op], ws];
	leaf[p_, kind_] := SpannedToken[p, ws, alg["Leaf"][kind, #] &];
	nullLeaf[x_Missing] := alg["Leaf"]["Symbol", "Null"];
	nullLeaf[x_] := x;
	(* an expression in brackets, a scope of its own: within a pattern, the operands in it take a : *)
	inGroup = ParseScoped["Group", RecRef[nested]];

	(* --- operands --- *)
	symbolLeaf = SpannedToken[syntaxToken["symbol"], ws, alg["Leaf"]["Symbol", #] &];
	blankLeaf = SpannedToken[syntaxToken["named_blank"], ws, alg["Leaf"]["Blank", #] &];
	patternBlankLeaf = SpannedToken[ParseCondition[syntaxToken["named_blank"], ! StringEndsQ[#, "."] &], ws, alg["Leaf"]["Blank", #] &];
	(* a long name, as it is spelt or as its character *)
	longOperator[name_String] := after[ParseChoice @@ (ParseLiteral /@ longNameSpellings[name]), wsAll];
	longPostfixOperator[name_String] := after[ParseChoice @@ (ParseLiteral /@ longNameSpellings[name]), ws];
	comma = after[ParseChoice @@ (ParseLiteral /@ Prepend[longNameSpellings["InvisibleComma"], ","]), wsAll];
	(* comma-separated expressions up to the closing bracket, a closer of
		its spellings; an empty one is Null *)
	items[close_String] := items[{close}];
	items[closes_List] := ParseChoice[
		ParseAction[ParseLookahead[ParseChoice @@ (ParseLiteral /@ closes)], {} &],
		ParseAction[ParseSepBy[ParseOptional[inGroup], comma], Function[nullLeaf /@ {##}]]
	];

	patternRight = RecCell[]; spanOperand = RecCell[]; compoundOperand = RecCell[]; tagLeft = RecCell[]; tagRight = RecCell[];
	integrandOperand = RecCell[]; spans = RecCell[]; bareSpans = RecCell[]; prefixAhead = RecCell[]; putRight = RecCell[];
	messageOperand = RecCell[]; messagePattern = RecCell[]; optionalRight = RecCell[];

	(* \[LeftFloor] x \[RightFloor] and the other brackets of long names *)
	longGroups = Map[Function[g,
		ParseAction[longOperator[g[[1]]] ~~ items[longNameSpellings[g[[2]]]] ~~ longPostfixOperator[g[[2]]],
			alg["Group"][SymbolName[g[[3]]], #2] &
		]
	], Select[$longNameTable["Groups"], #[[1]] =!= "LeftDoubleBracket" &]
	];
	(* f \[LeftDoubleBracket] i \[RightDoubleBracket], a part *)
	longCalls = ParseAction[longOperator["LeftDoubleBracket"] ~~ items[longNameSpellings["RightDoubleBracket"]] ~~ longPostfixOperator["RightDoubleBracket"],
		Function[{open, indices, close}, Function[e, alg["Infix"]["Part", Prepend[indices, e]]]]
	];
	(* \[Integral] f \[DifferentialD] x: the operand read whole, a differential
		in it a factor like any other; \[Integral]'s Integrate of a product that
		ends in one, by integralOf, and an integral round a contour its head of
		the operand *)
	integrals = Map[Function[row, ParseAction[
			ParseCondition[
				ParseAction[ParseSome[longOperator[row[[1]]]] ~~ RecRef[integrandOperand], Function[With[{parts = {##}}, integrand[Length[Flatten[{Most[parts]}]], Last[parts]]]]],
				integrandQ[#[[1]], #[[2]]] &
			],
			Function[r, integralOf[alg, SymbolName[row[[3]]], r[[2]], r[[1]]]]
	]],
		$longNameTable["Integrals"]
	];

	(* a : after an operand is the operand's, as CodeParser reads it: n:patt binds the name to its
		pattern, and a : after the pattern, or after a blank but _., makes an Optional; after any other
		operand a : is no operator. Within a pattern, a group inside it set aside, the operands take
		none: x:_:0 is an Optional of x:_ *)
	colonTaken = ParseCondition[ParseScope[], ! MatchQ[#, {___, "Pattern"}] &];
	patternUnit = ParseAction[symbolLeaf ~~ ParseOptional[ParseAction[operator[":"] ~~ colonTaken ~~ RecRef[patternRight] ~~
			ParseOptional[ParseAction[operator[":"] ~~ RecRef[optionalRight], #2 &]],
		{#3, #4} &
	]],
		Function[{name, s}, Which[
			MissingQ[s], name,
			MissingQ[s[[2]]], alg["Binary"]["Pattern", name, s[[1]]],
			True, alg["Binary"]["Optional", alg["Binary"]["Pattern", name, s[[1]]], s[[2]]]
		]]
	];
	blankUnit = ParseAction[patternBlankLeaf ~~ ParseOptional[ParseAction[operator[":"] ~~ colonTaken ~~ RecRef[optionalRight], #3 &]],
		If[MissingQ[#2], #1, alg["Binary"]["Optional", #1, #2]] &
	];
	(* ;; b and ;; at the start: Span[1, ...] *)
	spanStart = ParseAction[bareSpan, Function[f, f[alg["Leaf"]["Integer", "1"]]]];
	(* ?name and ??name, the query Information["name", LongForm -> ...] of
		the words after it, a tab among them a space, or of a string *)
	information = ParseAction[syntaxToken["information_query"] ~~
			ParseChoice[$string, ParseAction[$informationName, "\"" <> StringReplace[#, "\t" -> " "] <> "\"" &]] ~~ ws,
		Function[{query, name, w}, alg["Call"][alg["Leaf"]["Symbol", "Information"], {alg["Leaf"]["String", name],
			alg["Binary"]["Rule", alg["Leaf"]["Symbol", "LongForm"], alg["Leaf"]["Symbol", If[StringStartsQ[query, "??"], "True", "False"]]]
		}]]
	];
	otherUnits = ParseChoice[
		blankLeaf,
		ParseAction[ParseLookahead[ParseCharacter[DigitCharacter | "."]] ~~ SpannedToken[$number, ws, alg["Leaf"][numberKind[#], #] &], #2 &],
		leaf[$string, "String"],
		leaf[$slot, "Slot"],
		leaf[$out, "Out"],
		ParseAction[after[ParseLiteral["("], wsAll] ~~ inGroup ~~ after[ParseLiteral[")"], ws],
			alg["Group"]["Paren", {#2}] &
		],
		ParseAction[after[ParseLiteral["{"], wsAll] ~~ items["}"] ~~ after[ParseLiteral["}"], ws],
			alg["Group"]["List", #2] &
		],
		ParseAction[after[ParseLiteral["<|"], wsAll] ~~ items["|>"] ~~ after[ParseLiteral["|>"], ws],
			alg["Group"]["Association", #2] &
		],
		ParseAction[operator["<<"] ~~ leaf[$file, "File"], alg["Prefix"]["Get", #2] &],
		leaf[$freeform, "Freeform"],
		spanStart, information, Sequence @@ longGroups, Sequence @@ integrals
	];
	plainUnit = ParseChoice[symbolLeaf, otherUnits];
	unit = ParseChoice[patternUnit, blankUnit, otherUnits];

	(* --- postfix operators that read operands of their own --- *)
	call = ParseAction[after[longest["["], wsAll] ~~ ParseNotFollowedBy[ParseLiteral["["]] ~~ items["]"] ~~ after[ParseLiteral["]"], ws],
		Function[{open, look, args, close}, Function[h, alg["Call"][h, args]]]
	];
	(* e[[i, ...]]: a call whose one argument is a bracket of square
		brackets, trivia between them too *)
	part = ParseAction[after[ParseLiteral["["], wsAll] ~~ after[ParseLiteral["["], wsAll] ~~ items["]"] ~~ after[ParseLiteral["]"], wsAll] ~~ after[ParseLiteral["]"], ws],
		Function[{open, open2, indices, close, close2}, Function[e, alg["Infix"]["Part", Prepend[indices, e]]]]
	];
	(* a word of one token after a ::, a name, a blank, a number, a slot or a %, is its text *)
	word = leaf[text[ParseChoice[
			ParseOptional[$name] ~~ $blank,
			$name,
			ParseAction[ParseLookahead[ParseCharacter[DigitCharacter | "."]] ~~ $number, #2 &],
			$slot, $out
	]], "Tag"
	];
	messageName = ParseChoice[
		(* t::[a, ...], a type with parameters *)
		ParseAction[ParseLiteral["::"] ~~ after[ParseLiteral["["], wsAll] ~~ items["]"] ~~ after[ParseLiteral["]"], ws],
			Function[{colons, open, args, close}, Function[t,
				alg["Call"][alg["Call"][alg["Leaf"]["Symbol", "TypeSpecifier"], {t}], args]
			]]
		],
		(* as a notebook reads it, an operand after each ::, the parts one message name *)
		ParseAction[ParseSome[ParseAction[ParseLiteral["::"] ~~ RecRef[messageOperand], #2 &]],
			Function[With[{parts = {##}}, Function[s, alg["Infix"]["MessageName", Prepend[parts, s]]]]]
		]
	];
	derivative = ParseAction[syntaxToken["primes"] ~~ ws,
		Function[{primes, w}, Function[f, alg["Call"][
			alg["Call"][alg["Leaf"]["Symbol", "Derivative"], {alg["Leaf"]["Integer", ToString[StringLength[primes]]]}], {f}
		]]]
	];
	(* a ;; b ;; c: All where the operand after the first ;; is left out, but for one a prefix
		operator begins, the ;; after b only with an operand after it, and a ;; after the span the
		beginning of a span of its own, the spans a product. After a ;;, as a notebook reads it, a
		line break is whitespace, but for one before another ;; where the first has no operand
		before it: spans after an operand, bareSpans after none *)
	With[{operand = ParseAction[ParseNotFollowedBy[ParseLiteral[";;"]] ~~ RecRef[spanOperand], #2 &],
			all = alg["Leaf"]["Symbol", "All"], one = alg["Leaf"]["Integer", "1"],
			semi = after[longest[";;"], wsAll],
			bareSemi = after[longest[";;"], ParseChoice[ParseAction[wsAll ~~ ParseNotFollowedBy[ParseLiteral[";;"]], Null &], ws]]
	},
		With[{
				rest = ParseChoice[
					(* b, then ;; and c; a ;; after either begins a span of its own *)
					ParseAction[operand ~~ ParseOptional[ParseAction[semi ~~ operand, #2 &]] ~~
							ParseOptional[ParseAction[ParseLookahead[ParseLiteral[";;"]] ~~ RecRef[spans], #2 &]],
						Function[{b, c, next}, {b, c, next}]
					],
					(* b left out, then ;; and c, a ;; after c beginning a span of its own *)
					ParseAction[bareSemi ~~ operand ~~ ParseOptional[ParseAction[ParseLookahead[ParseLiteral[";;"]] ~~ RecRef[spans], #2 &]],
						Function[{s, c, next}, {Missing[], c, next}]
					],
					(* b left out, but where a prefix operator begins it, and a ;; after the first beginning a span of its own *)
					ParseAction[ParseNotFollowedBy[RecRef[prefixAhead]] ~~ ParseOptional[ParseAction[ParseLookahead[ParseLiteral[";;"]] ~~ RecRef[bareSpans], #2 &]],
						Function[{look, next}, {Missing[], Missing[], next}]
					]
				],
				value = Function[{a, b, c, next}, Prepend[If[MissingQ[next], {}, next[one]],
					alg["Infix"]["Span", Join[{a, If[MissingQ[b], all, b]}, If[MissingQ[c], {}, {c}]]]
				]]
		},
			SetRec[spans, ParseAction[semi ~~ rest, Function[{s, r}, Function[a, value[a, r[[1]], r[[2]], r[[3]]]]]]];
			SetRec[bareSpans, ParseAction[bareSemi ~~ rest, Function[{s, r}, Function[a, value[a, r[[1]], r[[2]], r[[3]]]]]]]
		];
		span = ParseAction[RecRef[spans], Function[f, Function[a, Replace[f[a], {{s_} :> s, l_ :> alg["Infix"]["Times", l]}]]]];
		bareSpan = ParseAction[RecRef[bareSpans], Function[f, Function[a, Replace[f[a], {{s_} :> s, l_ :> alg["Infix"]["Times", l]}]]]]
	];
	(* a; b; c, an operand left out Null, but for one a prefix operator begins; a ? or a ;; after a ;
		is a pattern test or a span of the compound, as a notebook reads a; ?b and a; ;; *)
	compound = ParseAction[ParseSome[ParseAction[postfixOperator[";"] ~~
			ParseChoice[ParseAction[ParseLookahead[RecRef[prefixAhead]] ~~ RecRef[compoundOperand], #2 &],
				ParseAction[ParseNotFollowedBy[ParseChoice[RecRef[prefixAhead], ParseLiteral["?"], ParseLiteral[";;"]]] ~~ ParseOptional[RecRef[compoundOperand]], #2 &],
				ParseAction[ParseLookahead[ParseChoice[ParseLiteral["?"], ParseLiteral[";;"]]], Missing[] &]
			], {#2} &
	]],
		Function[With[{parts = nullLeaf /@ Map[First, {##}]}, Function[a, alg["Infix"]["CompoundExpression", Prepend[parts, a]]]]]
	];
	(* the = of a set, before a number its . begins too, not the = of free-form input; and = then
		a . not a number's, trivia between them, an unset *)
	setOperator = after[syntaxToken["set_operator"], wsAll];
	unset = after[syntaxToken["unset_operator"], ws];
	tagSet = ParseAction[operator["/:"] ~~ RecRef[tagLeft] ~~ ParseChoice[
			ParseAction[unset, {"TagUnset"} &],
			ParseAction[operator[":="] ~~ RecRef[tagRight], {"TagSetDelayed", #2} &],
			ParseAction[setOperator ~~ RecRef[tagRight], {"TagSet", #2} &]
	],
		Function[{slash, lhs, rest}, Function[t, If[First[rest] === "TagUnset",
			alg["Binary"]["TagUnset", t, lhs],
			alg["Ternary"][First[rest], t, lhs, Last[rest]]
		]]]
	];
	(* >> or >>> and a file alone, else, as a notebook reads it, the expression after it: a file
		where the end, a newline, ;, , or a closer follows it *)
	put = ParseAction[ParseChoice[operator[">>>"], operator[">>"]] ~~ ParseChoice[
			ParseAction[leaf[syntaxToken["put_file"], "File"] ~~ ParseLookahead[syntaxToken["file_end"]], #1 &],
			RecRef[putRight]
	],
		Function[{o, file}, Function[x, alg["Binary"][If[o === ">>>", "PutAppend", "Put"], x, file]]]
	];

	(* --- operators whose parser gives the combining function --- *)
	binary[op_String, head_String] := ParseAction[operator[op], Function[o, Function[{l, r}, alg["Binary"][head, l, r]]]];
	prefix[op_String, head_String] := ParseAction[operator[op], Function[o, Function[x, alg["Prefix"][head, x]]]];
	postfix[op_String, head_String] := ParseAction[postfixOperator[op], Function[o, Function[x, alg["Postfix"][x, head]]]];
	flat[head_String] := Function[{operands, ops}, alg["Infix"][head, operands]];
	(* a + b - c: one sum, each term after a - negated *)
	plus = Function[{operands, signs}, alg["Infix"]["Plus", Prepend[
		MapThread[If[#2 === "-", alg["Prefix"]["Minus", #1], #1] &, {Rest[operands], signs}], First[operands]
	]]];
	(* a < b < c is Less[a, b, c]; a < b <= c is Inequality[a, Less, b, LessEqual, c] *)
	relation = Function[{operands, heads}, relationValue[alg, operands, heads]];
	divisible = Function[{operands, ops}, alg["Infix"]["Divisible", Reverse[operands]]];
	relationOp[op_String, head_String] := ParseAction[operator[op], head &];
	(* a b: a product where an operand follows an operand *)
	implicit = ParseAction[ParseLookahead[ParseChoice[
			ParseCharacter[LetterCharacter | DigitCharacter | "$" | "`" | "\"" | "_" | "#" | "%" | "(" | "{"],
			ParseLiteral["<|"], ParseLiteral["=["],
			ParseLiteral["."] ~~ ParseCharacter[DigitCharacter],
			$letter,
			ParseLookahead[ParseCharacter[_?prefixOnlyStartQ]] ~~ ParseChoice @@ (ParseLiteral /@ Catenate[longNameSpellings /@ $prefixOnlyNames])
	]],
		"*" &
	];
	(* a . not before a digit, which begins a number *)
	dot = after[ParseAction[longest["."] ~~ ParseNotFollowedBy[ParseCharacter[DigitCharacter]], #1 &], wsAll];

	(* the specs of the syntax's operators, {level, spec} each: none for a form
		the units read, and one for the two forms of Unset and the two of Put *)
	specs = Catenate[Map[Function[row, With[{s = row["Spelling"], head = row["Head"]}, Map[{row["Level"], #} &, Switch[row["Form"],
		"MessageName", {{"Postfix", messageName}},
		"Call", {{"Postfix", part}, {"Postfix", call}},
		"Derivative", {{"Postfix", derivative}},
		"Span", {{"Postfix", span}},
		"TagSet", {{"Postfix", tagSet}},
		"Unset", {{"Postfix", ParseAction[unset, Function[o, Function[x, alg["Postfix"][x, "Unset"]]]]}},
		"Put", If[head === "Put", {{"Postfix", put}}, {}],
		"Compound", {{"Postfix", compound}},
		"Pattern" | "Optional", {},
		"Ternary", {{"Ternary", operator[s], ParseAction[operator[s], Function[o, Function[{l, m, r}, alg["Call"][m, {l, r}]]]]}},
		"Prefix", {{"Prefix", If[head === "NotNot",
			ParseAction[operator[s], Function[o, Function[x, alg["Prefix"]["Not", alg["Prefix"]["Not", x]]]]],
			prefix[s, head]
		]}},
		"Postfix", If[head === "Unset", {}, {{"Postfix", postfix[s, head]}}],
		"InfixN", {Which[
			s === "", {"InfixN", implicit, flat[head]},
			row["Chain"] === "Relation", {"InfixN", relationOp[s, head], relation},
			row["Chain"] === "Plus", {"InfixN", operator[s], plus},
			s === ".", {"InfixN", dot, flat[head]},
			True, {"InfixN", operator[s], flat[head]}
		]},
		(* a ? after a pattern test is no Wolfram Language, as a notebook reads a?b?c *)
		"InfixL" | "InfixR", {{If[head === "PatternTest", "InfixNone", row["Form"]], Which[
			head === "At", ParseAction[operator[s], Function[o, Function[{l, r}, alg["Call"][l, {r}]]]],
			head === "SlashSlash", ParseAction[operator[s], Function[o, Function[{l, r}, alg["Call"][r, {l}]]]],
			s === "=", ParseAction[setOperator, Function[o, Function[{l, r}, alg["Binary"][head, l, r]]]],
			True, binary[s, head]
		]}}
	]]]], $syntaxOperators]];

	longSpecs = Join[
		Map[Function[row, With[{name = row[[1]], spec = heldLongInfixSpec[row]}, With[{head = spec[[3]], key = If[Length[spec] === 4, spec[[4]], None]}, {spec[[1]], Which[
			key === "Relation",
				{"InfixN", ParseAction[longOperator[name], head &], relation},
			key === "Plus",
				{"InfixN", ParseAction[longOperator[name], "-" &], plus},
			key === "Divisible",
				{"InfixN", longOperator[name], divisible},
			StringQ[key],
				{"InfixN", longOperator[name], flat[head]},
			head === "At",
				{spec[[2]], ParseAction[longOperator[name], Function[o, Function[{l, r}, alg["Call"][l, {r}]]]]},
			True,
				{spec[[2]], ParseAction[longOperator[name], Function[o, Function[{l, r}, alg["Binary"][head, l, r]]]]}
		]}]]],
			$heldLongInfix
		],
		Map[{#[[4]], {"Prefix", With[{head = heldLongHead[#]}, ParseAction[longOperator[#[[1]]], Function[o, Function[x, alg["Prefix"][head, x]]]]]}} &, $heldLongPrefix],
		Map[{#[[4]], {"Postfix", With[{head = heldLongHead[#]}, ParseAction[longPostfixOperator[#[[1]]], Function[o, Function[x, alg["Postfix"][x, head]]]]]}} &,
			$longNameTable["Postfix"]
		],
		{{"Call", {"Postfix", longCalls}}}
	];
	specs = Join[specs, longSpecs];

	table[u_, min_Integer] := ParseOperatorTable[u, levelsAbove[specs, min]];
	(* the operators that bind more tightly than min, and the prefix ones of any precedence *)
	prefixedTable[u_, min_Integer] := ParseOperatorTable[u, levelsAbove[Select[specs, #[[2, 1]] === "Prefix" || precedenceValue[First[#]] > min &], -1]];
	(* what begins an operand with an operator: a prefix operator, a << or an integral *)
	SetRec[prefixAhead, ParseChoice @@ Join[Cases[specs, {_, {"Prefix", p_}} :> p], {operator["<<"]}, longOperator /@ $longNameTable["Integrals"][[All, 1]]]];
	SetRec[integrandOperand, table[unit, $integralPrecedence]];
	SetRec[patternRight, ParseScoped["Pattern", table[plainUnit, $codeParserPrecedence["Fake`PatternColon"]]]];
	SetRec[optionalRight, ParseScoped["Optional", table[unit, $codeParserPrecedence["Fake`OptionalColon"]]]];
	SetRec[putRight, table[unit, $codeParserPrecedence["GreaterGreater"]]];
	(* a span's operand: what binds more tightly than ;;, and a prefix operator of any precedence,
		as in any other operand, its operand all that binds more tightly than it, as CodeParser reads
		it [W15 bug] *)
	With[{lows = Select[specs, #[[2, 1]] === "Prefix" && precedenceValue[First[#]] <= $codeParserPrecedence["SemiSemi"] &]},
		SetRec[spanOperand, table[ParseChoice[
				Sequence @@ Map[Function[s, ParseAction[s[[2, 2]] ~~ prefixedTable[unit, precedenceValue[First[s]]], #1[#2] &]], lows], unit
		],
			$codeParserPrecedence["SemiSemi"]
		]]
	];
	(* a message name's operand, as a notebook reads it: a name or a blank with a colon after it the
		pattern, its default too, but within a pattern or a default, where the colon is not the
		operand's; a string its value; a word of one token its text; else a group, a << and its file,
		a query, or a prefix operator and its operand, all that binds more tightly than it *)
	SetRec[messagePattern, table[ParseChoice[patternUnit, blankUnit, blankLeaf], $codeParserPrecedence["Fake`OptionalColon"] - 1]];
	SetRec[messageOperand, ParseChoice[
		ParseAction[ParseLookahead[syntaxToken["message_pattern_start"]] ~~ ParseCondition[ParseScope[], ! MatchQ[#, {___, "Pattern" | "Optional"}] &] ~~
			RecRef[messagePattern], #3 &],
		leaf[$string, "String"],
		(* a string not closed, as a notebook reads a::"b: a word of its text to the end of the source *)
		leaf[syntaxToken["unterminated_tag"], "Tag"],
		word,
		ParseAction[ParseLookahead[ParseChoice[ParseLiteral["("], ParseLiteral["{"], ParseLiteral["<|"], ParseLiteral["<<"], ParseLiteral["?"]]] ~~ otherUnits, #2 &],
		Sequence @@ Map[Function[s, ParseAction[s[[2, 2]] ~~ prefixedTable[unit, precedenceValue[First[s]]], #1[#2] &]],
			Select[specs, #[[2, 1]] === "Prefix" &]
		]
	]];
	SetRec[compoundOperand, table[unit, $codeParserPrecedence["Semi"]]];
	SetRec[tagLeft, table[unit, $codeParserPrecedence["Equal"]]];
	SetRec[tagRight, table[unit, $codeParserPrecedence["Equal"] - 1]];
	table[unit, 0]
]

(* ::Section:: *)
(*The held algebra*)

held[e_HoldComplete] := <|"Expr" -> e, "Literal" -> False|>

(* HoldComplete[h], {HoldComplete[a], ...} -> HoldComplete[h[a, ...]]: up to three arguments by
	one rule, more by joining them *)
heldCall[HoldComplete[h_], {}] := HoldComplete[h[]]
heldCall[HoldComplete[h_], {HoldComplete[a_]}] := HoldComplete[h[a]]
heldCall[HoldComplete[h_], {HoldComplete[a_], HoldComplete[b_]}] := HoldComplete[h[a, b]]
heldCall[HoldComplete[h_], {HoldComplete[a_], HoldComplete[b_], HoldComplete[c_]}] := HoldComplete[h[a, b, c]]
heldCall[HoldComplete[h_], args_List] :=
	Replace[Join @@ Prepend[args, HoldComplete[]], HoldComplete[a___] :> HoldComplete[h[a]]]

(* A symbol from its name, held: the one place the grammar asks the
	kernel's reader for an expression. Nothing else makes a symbol without
	evaluating it, since Symbol[name] gives the symbol's value; the name is
	one the grammar has read whole, and it is read under HoldComplete. A
	kernel with a primitive that interns a name gives it here instead.
	A name that holds a character of linear syntax's escapes, \! \( \* and
	the rest, as a notebook keeps them, is no symbol's: the kernel's reader
	would read it as the linear syntax the characters stand for and make
	its boxes, evaluating each \* among them. It is read here as its
	spelling with backslashes is, its groups as boxes alone, LinearBoxes of
	them after a \!: the one expression the fast reader, which reads
	linear syntax, reads that spelling as, else $Failed. The spelling
	holds none of the characters, so its names take the ordinary path.
	The literal characters are the codes in WolframLanguageSyntax.wl's
	"boxescape" table; obtain the spellings only when a name contains one. *)
heldName[name_String] := If[
	StringFreeQ[name, {"\:f7c0", "\:f7c1", "\:f7c2", "\:f7c5", "\:f7c6", "\:f7c7", "\:f7c8", "\:f7c9", "\:f7ca", "\:f7cb", "\:f7cc", "\:f7cd"}],
	ToExpression[name, InputForm, HoldComplete],
	With[{spellings = Map[FromCharacterCode[#[[2]]] -> "\\" <> #[[1]] &, $syntax["boxescape"]]},
		Replace[
			Block[{$fastHeldReader = True}, WolframLanguageHeld[StringReplace[name, spellings]]],
			{{held_HoldComplete} :> held, _ :> $Failed}
		]
	]
]

(* a symbol leaf: the letterlike characters that are other symbols' names, Infinity, Pi, Degree, E
	and I, read as those symbols, as Wolfram 15 reads a name standing alone, which a kernel whose
	ToExpression is this reader would read as symbols of their own; the head of a blank and the name
	of a pattern keep the name *)
heldLeafName[name_String] := Replace[name, {
	"\[Infinity]" -> HoldComplete[Infinity], "\[Pi]" -> HoldComplete[Pi], "\[Degree]" -> HoldComplete[Degree],
	"\[ExponentialE]" -> HoldComplete[E], "\[ImaginaryI]" -> HoldComplete[I], "\[ImaginaryJ]" -> HoldComplete[I],
	other_ :> heldName[other]
}]

heldSymbol[name_String] := heldSymbol[name] = heldName["System`" <> name]

symbolCall[name_String, args_List] := heldCall[heldSymbol[name], args]

(* -x, as a notebook reads it: a number literal right after the minus, an integer or a real, folds
	it in, anything else, a product, a rational as 1*^-3 is and a number in parentheses too, is
	Times[-1, x] *)
negated[x_Association] := negatedHeld[x["Expr"], If[x["Literal"], 1, 0]]

(* the same of a held expression, its mark 1 for a number literal *)
negatedHeld[HoldComplete[n : (_Integer | _Real)], 1] := With[{m = -n}, HoldComplete[m]]
negatedHeld[e_HoldComplete, _] := Replace[e, HoldComplete[x_] :> HoldComplete[Times[-1, x]]]

(* x_h, __, x___., ...: the name before the underscores, their count, and
	the head or the . after them *)
blankExpression::usage = "blankExpression[s] gives the pattern of the blank text s, x_h, __, x___. and the like, held."
blankExpression[s_String] := With[{underscores = StringPosition[s, "_"]},
	{name = StringTake[s, First[First[underscores]] - 1], count = Length[underscores], head = StringDrop[s, First[Last[underscores]]]},
	If[head === ".", heldCall[heldSymbol["Optional"], {namedBlank[name, count, ""]}], namedBlank[name, count, head]]
]

namedBlank::usage = "namedBlank[name, count, head] gives the blank of count underscores and the head, \"\" for none, named name, \"\" \
for none, held."
namedBlank["", count_Integer, head_String] := headBlank[count, head]
namedBlank[name_String, count_Integer, head_String] := heldCall[heldSymbol["Pattern"], {heldName[name], headBlank[count, head]}]

headBlank::usage = "headBlank[count, head] gives the blank of count underscores and the head, \"\" for none, held."
headBlank[count_Integer, ""] := $heldBlanks[[count]]
headBlank[count_Integer, head_String] := heldCall[heldSymbol[$blankNames[[count]]], {
	(* a blank's head of a letterlike name is the symbol of that name, as Wolfram 15 reads _\[Pi], where
		the name alone would read as Pi: the name read with the context it is made in *)
	If[ MemberQ[{"\[Infinity]", "\[Pi]", "\[Degree]", "\[ExponentialE]", "\[ImaginaryI]", "\[ImaginaryJ]"}, head],
		ToExpression[$Context <> head, InputForm, HoldComplete],
		heldName[head]
	]
}]

$blankNames = {"Blank", "BlankSequence", "BlankNullSequence"}
$heldBlanks := $heldBlanks = symbolCall[#, {}] & /@ $blankNames

slotExpression::usage = "slotExpression[s] gives the slot of the text s, #, #2, ##, #name or #\"name\", held."
slotExpression[s_String] /; StringStartsQ[s, "#\""] := symbolCall["Slot", {HoldComplete @@ {stringValue[StringDrop[s, 1]]}}]
slotExpression[s_String] := symbolCall[If[StringStartsQ[s, "##"], "SlotSequence", "Slot"], {slotArgument[StringDelete[s, "#"]]}]

slotArgument::usage = "slotArgument[rest] gives the argument of a slot of the text rest after its #s, held: 1 for none, a number, or a \
name."
slotArgument[""] := HoldComplete[1]
slotArgument[rest_String] /; StringMatchQ[rest, DigitCharacter ..] := HoldComplete @@ {FromDigits[rest]}
slotArgument[rest_String] := HoldComplete @@ {longNamesRead[rest]}

(* a name's text, each long name in it that is a letter its character *)
longNamesRead[s_String] := If[ StringFreeQ[s, "\\["], s,
	StringReplace[s, "\\[" ~~ name : (LetterCharacter | DigitCharacter) .. ~~ "]" /; KeyExistsQ[longNameCharacters[], name] :> longNameCharacters[][name]]
]

(* %: Out[]; %%: Out[-2]; %3: Out[3] *)
outExpression::usage = "outExpression[s] gives the Out of the text s, %, %% or %3, held."
outExpression[s_String] := symbolCall["Out", outArguments[StringCount[s, "%"], StringDelete[s, "%"]]]

outArguments::usage = "outArguments[count, digits] gives the arguments of the Out of count %s and the digits after them, held."
outArguments[_Integer, digits_String] /; digits =!= "" := {HoldComplete @@ {FromDigits[digits]}}
outArguments[1, ""] := {}
outArguments[count_Integer, ""] := {HoldComplete @@ {-count}}

(* ::Section:: *)
(*Numbers*)

(* The value of a number's text: b^^digits in base b, a . for a real, a `
	and its precision or a `` and its accuracy, in digits of the base, and
	*^e for a power of the base. A real without a mark is a machine real,
	unless its digits are more than a machine real holds; it then keeps
	the accuracy its digits give [WL 15.0.0]. *)
numberValue::usage = "numberValue[s] gives the value of the number text s."
numberValue[s_String] := Which[
	DigitQ[s],
		FromDigits[s],
	StringFreeQ[s, "^" | "*" | "`"],
		decimalValue[s],
	True,
		markedNumberValue[s]
]

(* a real of digits and a point alone: the machine real nearest its value, or, with more digits
	than a machine real holds, its value at the accuracy its digits give, as markedNumberValue reads
	one with no mark *)
decimalValue::usage = "decimalValue[s] gives the value of the text s of digits and a point."
decimalValue[s_String] := pointValue[StringSplit[s, ".", All]]

pointValue::usage = "pointValue[{whole, fraction}] gives the value of the digits whole, a point and the digits fraction."
pointValue[{whole_String, fraction_String, ___String}] := With[{digits = whole <> fraction},
	{exact = FromDigits[digits] / 10^StringLength[fraction]},
	If[significantDigits[digits, 10], SetAccuracy[exact, StringLength[fraction]], machineReal[exact]]
]

(* A number's text with a base, a power of the base or a mark: the base before ^^, the power after
	*^, the mark, a ` of a precision or a `` of an accuracy, and its digits, and the digits before
	and after the point, valued as numberValue says. *)
markedNumberValue::usage = "markedNumberValue[s] gives the value of the number text s that has a base, a power of the base or a mark."
markedNumberValue[s_String] := With[
	{base = If[StringContainsQ[s, "^^"], FromDigits[First[StringSplit[s, "^^"]]], 10], unbased = Last[StringSplit[s, "^^"]]},
	{exponent = If[StringContainsQ[unbased, "*^"], signedValue[Last[StringSplit[unbased, "*^"]]], 0]},
	markedValue[base, exponent, numberMark[First[StringSplit[unbased, "*^"]]], StringContainsQ[s, "*^"]]
]

numberMark::usage = "numberMark[text] gives {the digits of the number text before its mark, the mark None, \"Precision\" or \"Accuracy\", \
the text of the mark's digits}."
numberMark[text_String] := Replace[StringPosition[text, "`", 1], {
	{} :> {text, None, ""},
	{{at_Integer, _Integer}} :> If[StringTake[text, {at, Min[at + 1, StringLength[text]]}] === "``",
		{StringTake[text, at - 1], "Accuracy", StringDrop[text, at + 1]},
		{StringTake[text, at - 1], "Precision", StringDrop[text, at]}
	]
}]

(* a value at the precision of its mark; a precision below $MinPrecision is $MinPrecision, with the
	message Wolfram 15 gives as it reads the literal, Precision::precsm, the precision a real *)
markedPrecisionValue::usage = "markedPrecisionValue[x, precision] gives x at the precision of its mark, as Wolfram 15 reads it."
markedPrecisionValue[x_, precision_] := (
	If[precision < $MinPrecision, Message[Precision::precsm, N[precision]]];
	Quiet[SetPrecision[x, precision], SetPrecision::precsm]
)

markedValue::usage = "markedValue[base, exponent, {digits, mark, markText}, powered] gives the value of the digits text of the base, the \
power exponent of the base, and the mark, powered True where the text has a *^."
markedValue[base_Integer, exponent_, {text_String, mark_, markText_String}, powered_] := With[
	{whole = First[StringSplit[text, ".", All]], fraction = If[StringContainsQ[text, "."], StringSplit[text, ".", All][[2]], ""]},
	{digits = FromDigits[whole <> fraction, base], scale = exponent - StringLength[fraction], point = StringContainsQ[text, "."]},
	Which[
		mark === None && !point,
			If[digits === 0, 0, digits base^scale],
		mark === "Accuracy",
			accurateValue[digits, base, scale, signedValue[markText]],
		(* a zero of a precision: an integer one exact [WL 15.0.0] *)
		mark === "Precision" && markText =!= "" && digits === 0,
			If[point, 0., 0],
		mark === "Precision" && markText =!= "",
			With[{precision = digitsInBase[signedValue[markText], base]}, markedPrecisionValue[scaledValue[digits, base, scale, Max[precision, 0]], precision]],
		mark === None && significantDigits[whole <> fraction, base, powered],
			longValue[digits, base, scale, StringLength[fraction] - exponent],
		True,
			machineValue[digits, base, scale]
	]
]

(* "-12", "3.5", ".5" -> the exact value *)
signedValue[t_String] := With[{unsigned = StringDelete[t, "+" | "-"]},
	If[StringStartsQ[t, "-"], -1, 1] * If[StringContainsQ[unsigned, "."],
		With[{parts = StringSplit[unsigned, ".", All]}, FromDigits[parts[[1]] <> parts[[2]]] / 10^StringLength[parts[[2]]]],
		FromDigits[unsigned]
	]
]

(* a count of digits of the base, in decimal digits, by the bits they are [WL 15.0.0] *)
digitsInBase[n_, 10] := n
digitsInBase[n_, base_Integer] := N[n] Log2[N[base]] Log10[2.]

(* more digits than a machine real holds: of base b, Floor[53 / Log2[b]] + 2 of them, 17 decimal
	ones, but the 53 of base 2, and with a power of the base never fewer than 17 [WL 15.0.0] *)
significantDigits[digits_String, base_Integer, scaled_ : False] := With[{count = StringLength[StringDelete[digits, StartOfString ~~ "0" ..]]},
	count > If[TrueQ[scaled], Max[17, machineDigits[base]], machineDigits[base]]
]
machineDigits[base_Integer] := Which[base === 10, 17, base === 2, 53, True, Floor[53 / Log2[base]] + 2]

(* digits times the base to the power scale at the accuracy of a digits of the base: exactly made
	where the power is small enough to make, else at the precision Wolfram 15 counts in bits, zero
	at the accuracy where the value is below it [WL 15.0.0] *)
accurateValue[digits_Integer, base_Integer, scale_Integer, a_] := If[ Abs[scale] <= 10000, SetAccuracy[digits base^scale, digitsInBase[a, base]],
	With[{p = bitsPrecision[digits, base, scale, a]}, If[p <= 0, SetAccuracy[0, digitsInBase[a, base]], SetPrecision[scaledValue[digits, base, scale, p], p]]]
]

(* a number of no mark with more digits than a machine real holds, digits times the base to the
	power scale, a digits of the base after its point: at the precision Wolfram 15 counts in bits
	[WL 15.0.0] *)
longValue[digits_Integer, base_Integer, scale_Integer, a_] := With[{p = bitsPrecision[digits, base, scale, a]}, SetPrecision[scaledValue[digits, base, scale, p], p]]

(* the precision, in decimal digits, of digits times the base to the power scale at the accuracy of
	a digits of the base: the bits of the accuracy and of the value's magnitude [WL 15.0.0] *)
bitsPrecision[digits_Integer, base_Integer, scale_Integer, a_] := (a Log2[N[base]] + (N[Log2[digits]] + scale Log2[N[base]])) Log10[2.]

(* Digits times the base to the power scale: exact where the power is small enough to make, else
	at a working precision, wp digits of the value kept through the power. A power past
	$MaxNumber overflows, as the kernel's reader's does. *)
scaledValue[digits_Integer, base_Integer, scale_Integer, wp_] := If[ Abs[scale] <= 10000, digits base^scale,
	N[digits, wp + 10] N[base, wp + 10 + Log10[N[Abs[scale]]]]^scale
]

(* the decimal exponent of digits times the base to the power scale *)
magnitude[digits_Integer, base_Integer, scale_Integer] := If[digits === 0, -Infinity, N[Log10[digits]] + scale N[Log10[base]]]

(* a real with no precision of its own, digits times the base to the power scale: the machine
	real nearest it, zero where it is too small for one, and the value at machine precision where it
	is too large; below $MinNumber an underflow [WL 15.0.0] *)
machineValue[0, _Integer, _Integer] := 0.
machineValue[digits_Integer, base_Integer, scale_Integer] := If[ Abs[scale] <= 10000, machineReal[digits base^scale],
	With[{m = magnitude[digits, base, scale]},
		(* by its difference, as a comparison of machine reals takes ones near each other for equal *)
		Which[m - N[Log10[$MinNumber]] < 0, Message[General::unfl]; Underflow[], m < -400, 0., m <= 400, machineReal[digits base^scale], True, N[scaledValue[digits, base, scale, 20]]]
	]
]

(* The machine real nearest an exact value, as Wolfram 15's ToExpression and a notebook read one: by
	the power of 2 at or below it, from the bits of its numerator and denominator, its 53 bits rounded
	to the nearest, halves to even, where N of the exact value can be a bit away, as N[1234/10^23]
	is. Below the least normal one the subnormal nearest it, by its multiple of the least
	subnormal, zero where that is nearer, and past the greatest the value at machine precision
	[WL 15.0.0]. *)
machineReal[x_] := Which[
	x == 0,
		0.,
	Abs[x] > $MaxMachineNumber,
		N[x],
	Abs[x] >= 2^-1022,
		nearestMachineReal[x],
	True,
		With[{k = Round[Abs[x] 2^1074]}, If[k === 0, 0., Quiet[N[Sign[x] k / 2^1074], General::munfl]]]
]

nearestMachineReal::usage = "nearestMachineReal[x] gives the machine real nearest the exact value x, at least the least normal one."
nearestMachineReal[x_] := With[{a = Abs[x]},
	{bits = BitLength[Numerator[a]] - BitLength[Denominator[a]]},
	{exponent = If[a < 2^bits, bits - 1, bits]},
	Sign[x] roundedMachineReal[Round[a 2^(52 - exponent)], exponent]
]

roundedMachineReal::usage = "roundedMachineReal[m, e] gives the machine real of the 53-bit mantissa m and the exponent e, a mantissa \
rounded up to 2^53 the next power of 2."
roundedMachineReal[m_Integer, e_Integer] := If[m === 2^53, N[2^(e + 1)], N[m 2^(e - 52)]]

(* ::Section:: *)
(*Strings*)

(* The characters of a string's text: its escapes decoded, an unknown one
	kept as written [WL 15.0.0]. A \ before a return or a newline continues
	the line, the newline after a return staying. *)
stringValue[s_String] := With[{inner = StringTake[s, {2, -2}]},
	If[StringFreeQ[inner, "\\"], inner, escapedText[inner]]
]

(* A text's escapes decoded by the typed code, or by the rules where it leaves them to them. Code
	that Compile made, which takes longer for each character than the rules, leaves a text of more
	than 128 characters to them. *)
escapedText[text_String] := If[ StringLength[text] > 128 && Head[fastStringValueFunction] === CompiledFunction,
	StringReplace[text, $escapes],
	With[{decoded = fastStringValueFunction[Developer`ToPackedArray[ToCharacterCode[text]], $fastEscapeTable, $fastLongCharTable]},
		If[First[decoded] === 0, FromCharacterCode[Rest[decoded]], StringReplace[text, $escapes]]
	]
]

(* {lead, radix, n}: a backslash, the lead and n digits of the radix, the character of that code.
	The rule is made by replacement in a held one, which renames none of its pattern variables, as
	With would *)
escapeCodeRule[{lead_String, radix_Integer, n_Integer}] := ReleaseHold[ReplaceAll[
	Hold[start ~~ digits : Repeated[digit, {count}] :> FromCharacterCode[FromDigits[digits, base]]],
	{start -> "\\" <> lead, digit -> If[radix === 8, CharacterRange["0", "7"], HexadecimalCharacter], count -> n, base -> radix}
]]

(* the escapes of a string, as the syntax declares them: a backslash and a character, a character
	code, a long name, and the escapes of linear box syntax *)
$escapes = Join[
	Map[("\\" <> #[[1]]) -> If[IntegerQ[#[[2]]], FromCharacterCode[#[[2]]], #[[2]]] &, $syntax["escape"]],
	Map[escapeCodeRule, $syntax["escapecode"]],
	{"\\[" ~~ name : (LetterCharacter | DigitCharacter) .. ~~ "]" /; KeyExistsQ[longNameCharacters[], name] :> longNameCharacters[][name]},
	Map[("\\" <> #[[1]]) -> FromCharacterCode[#[[2]]] &, $syntax["boxescape"]]
]


(* the character of each long name, "Alpha" -> the letter alpha, as
	Wolfram 15's front end reads it (Languages/LongNameCharacters.wl,
	recorded by dev/freeze-longname-characters.wls), read at the first long
	name a string holds *)
longNameCharacters[] := longNameCharacters[] = Map[FromCharacterCode, Get[FileNameJoin[{$languagesDirectory, "LongNameCharacters.wl"}]]]

(* a leaf's expression, held *)
heldLeafValue["Integer" | "Real", s_String] := HoldComplete @@ {numberValue[s]}
heldLeafValue["String", s_String] := HoldComplete @@ {stringValue[s]}
heldLeafValue["Symbol", s_String] := heldLeafName[s]
heldLeafValue["Blank", s_String] := blankExpression[s]
heldLeafValue["Slot", s_String] := slotExpression[s]
heldLeafValue["Out", s_String] := outExpression[s]
heldLeafValue["Tag", s_String] := HoldComplete[s]
heldLeafValue["File", s_String] := HoldComplete @@ {If[StringStartsQ[s, "\""], stringValue[s], fileValue[s]]}
heldLeafValue["Boxes", s_String] := linearHeld[s]
(* =[text] is FreeformEvaluate["text"], its escapes decoded, as those of a file are, and, as a
	notebook reads it, from its first character that is no whitespace to the end of its line, a
	space where nothing is left *)
heldLeafValue["Freeform", s_String] := symbolCall["FreeformEvaluate", {HoldComplete @@ {freeformText[fileValue[StringTake[s, {3, -2}]]]}}]

freeformText[s_String] := Replace[StringReplace[s, {StartOfString ~~ (" " | "\t" | "\n" | "\r") .. -> "", ("\n" | "\r") ~~ ___ ~~ EndOfString -> ""}], "" -> " "]

heldLeaf["Integer" | "Real", s_String] := <|"Expr" -> heldLeafValue["Integer", s], "Literal" -> True|>
heldLeaf[kind_String, s_String] := held[heldLeafValue[kind, s]]

(* ::Section:: *)
(*Linked lists*)

(* A linked list is {first, rest}, the empty one {}: a step of a loop that puts an item on one
	neither copies it nor writes over it. *)
linkedItems::usage = "linkedItems[list] gives the items of the linked list {first, {second, ... {}}}, the first first."
linkedItems[list_List] := First /@ Most[NestWhileList[Last, list, # =!= {} &]]

(* ::Section:: *)
(*Linear syntax*)

(* The boxes of linear syntax as Wolfram 15's reader reads them: a \( to its \) its boxes, a \!
	before it LinearBoxes of them, all held. Inside, \^ \_ \% \& \+ \/ \@ \` build the boxes they
	name from the box on either side, \( \) group, \* reads the input after it, and the rest is
	rows of tokens, nested as their concrete syntax tree nests them. Text that is no linear syntax, a
	\% after no script or a \* before no input, stops reading at its first such token: the group is
	LinearBoxes of the Failure that says where [WL 15.0.0]. A \! may have blanks and comments after
	it, before its \(. *)
linearHeld::usage = "linearHeld[s] gives the boxes of the linear syntax s, \\(...\\) or \\!\\(...\\), held, or LinearBoxes of the \
Failure of text that is no linear syntax."
linearHeld[s_String] := With[{interpret = StringStartsQ[s, "\\!"]},
	{open = Which[!interpret, 1, StringStartsQ[s, "\\!\\("], 3, True, linearOpen[s]]},
	{inner = StringTake[s, {Min[open + 2, StringLength[s] + 1], If[StringEndsQ[s, "\\)"], -3, -1]}]},
	Replace[Reap[linearGroup[inner], linearStop], {
		{boxes_, {}} :> ReplaceAll[HoldComplete @@ {If[interpret, LinearBoxes[boxes], boxes]}, linearInput[HoldComplete[e_]] :> e],
		{_, {stops_List}} :> HoldComplete @@ {LinearBoxes[linearFailure[First[SortBy[stops, First]], open + 1]]}
	}]
]

linearOpen::usage = "linearOpen[s] gives where the \\( of the linear syntax s begins, after its \\! and the blanks and comments \
after it, by the lexer's tokens."
linearOpen[s_String] := 2 + tokenStart[lexedCodes[paddedCodes[ToCharacterCode[StringDrop[s, 2]]]], 1]

(* Where reading stops in a group's text, each scan says to linearStop, as {the first character of
	the token there, the character past it, whether it is an escape of linear syntax read outside
	it}, the places those of the text it scans; the first of them is where the group's reading stops. *)
linearFailure::usage = "linearFailure[{position, end, escape}, offset] gives the Failure of a group of linear syntax whose reading stops \
at its token from the character position to before end of its text, which begins offset characters into the group, escape True for an \
escape of linear syntax read outside it."
linearFailure[{position_Integer, end_Integer, escape_}, offset_Integer] := Failure["LinearSyntax", <|
	"MessageTemplate" -> "Reading the linear syntax stopped at its character `Position`.",
	"MessageParameters" -> <|"Position" -> position + offset|>,
	"Position" -> position + offset,
	"End" -> end + offset,
	"Escape" -> escape
|>]

innerGroup::usage = "innerGroup[s, offset] gives the boxes of the text s of a group inside another, whose text holds it offset \
characters in, and says where its reading stops in the other's text."
innerGroup[s_String, offset_Integer] := Replace[Reap[linearGroup[s], linearStop], {boxes_, stops_List} :> (
	Scan[Function[stop, Sow[{First[stop] + offset, stop[[2]] + offset, Last[stop]}, linearStop]], Catenate[stops]];
	boxes
)]

(* the boxes of a group's text: a form's, after its \`, else its row's *)
linearGroup::usage = "linearGroup[s] gives the boxes of the text s of a group: a form's, after its \\`, else its row's."
linearGroup[s_String] := With[{pieces = linearPieces[s]},
	Replace[FirstPosition[pieces, {"Form"}, {0}, {1}], {
		{0} :> linearRow[pieces],
		{form_Integer} :> FormBox[linearRow[Drop[pieces, form]], linearForm[Take[pieces, form - 1]]]
	}]
]

(* the pieces of a group's text: {"Text", t}, {"Box", boxes}, {"Op", o, at} for a box operator at at, and
	{"Form"}; a newline or a tab in the text is whitespace, and \  \t \n are their boxes. A string in
	the text is text as it is, its escapes and blanks its own [WL 15.0.0]. The text is
	read an escape or a character at a time, the state {its characters, where it goes on, the pieces
	read, a linked list, the text not yet a piece}. A scan's data rides in its state, not in a pure
	function's body, which Wolfram 15 would walk at every step. *)
linearPieces::usage = "linearPieces[s] gives the pieces of the text s of a group of linear syntax."
linearPieces[s_String] := Reverse @ linkedItems @ textFlushed @ Rest @ NestWhile[linearPieceStep, {Characters[s], 1, {}, ""}, scanOnQ]

scanOnQ::usage = "scanOnQ[{characters, at, ...}] is True where the scan's place at is still among its characters."
scanOnQ[{characters_List, at_Integer, ___}] := at <= Length[characters]

textFlushed::usage = "textFlushed[{at, pieces, text}] gives the pieces with the text as a piece of its own, where there is any."
textFlushed[{_Integer, pieces_List, ""}] := pieces
textFlushed[{_Integer, pieces_List, text_String}] := {{"Text", text}, pieces}

linearPieceStep::usage = "linearPieceStep[{characters, at, pieces, text}] gives the state after the escape or the character at at."
linearPieceStep[{characters_List, at_Integer, pieces_List, text_String}] /; characters[[at]] === "\\" && at < Length[characters] :=
	Prepend[linearEscapeStep[characters, at, characters[[at + 1]], pieces, text], characters]
linearPieceStep[{characters_List, at_Integer, pieces_List, unread_String}] /; characters[[at]] === "\"" := With[{end = stringEnd[characters, at]},
	{characters, end, pieces, unread <> StringJoin[Take[characters, {at, end - 1}]]}
]
linearPieceStep[{characters_List, at_Integer, pieces_List, text_String}] :=
	{characters, at + 1, pieces, text <> If[MemberQ[{"\n", "\r", "\t"}, characters[[at]]], " ", characters[[at]]]}

linearEscapeStep::usage = "linearEscapeStep[characters, at, c, pieces, text] gives the state after the escape \\c at at."
linearEscapeStep[characters_List, at_Integer, "(", pieces_List, text_String] := With[{close = groupClose[characters, at + 2]},
	{
		First[close],
		{{"Box", innerGroup[StringJoin[Take[characters, {at + 2, If[Last[close] === 0, First[close] - 3, Length[characters]]}]], at + 1]}, textFlushed[{at, pieces, text}]},
		""
	}
]
(* A \) closes the group. A \! in a group before a group, blanks between them, reads it as input:
	LinearBoxes of its boxes, which the kernel reads before the boxes around it. Right before a box
	operator that takes a box before it, it is that box, the character \:f7c1 that \! stands for.
	Before any other token reading stops there, the caret past a string, past a comment's opening,
	at an escape after blanks and past one right after the \!, past a token that begins an
	expression, and at any other token [WL 15.0.0]. *)
linearEscapeStep[characters_List, at_Integer, c : ")" | "!", pieces_List, pending_String] := If[c === ")",
	{at + 2, pieces, pending},
	With[{next = NestWhile[# + 1 &, at + 2, # <= Length[characters] && MemberQ[{" ", "\t", "\n", "\r"}, characters[[#]]] &]},
		Which[
			next < Length[characters] && characters[[next]] === "\\" && characters[[next + 1]] === "(",
				With[{close = groupClose[characters, next + 2]}, {
					First[close],
					{
						{"Box", LinearBoxes[innerGroup[StringJoin[Take[characters, {next + 2, If[Last[close] === 0, First[close] - 3, Length[characters]]}]], next + 1]]},
						textFlushed[{at, pieces, pending}]
					},
					""
				}],
			next === at + 2 && next < Length[characters] && characters[[next]] === "\\" && MemberQ[{"^", "_", "/", "&", "+"}, characters[[next + 1]]],
				{at + 2, {{"Box", "\:f7c1"}, textFlushed[{at, pieces, pending}]}, ""},
			(* the caret: an operand, a prefix operator, a query's ?, a << and its file, or a bracket that
				opens one begins an expression *)
			True,
				Sow[{next, Which[
					next > Length[characters], next,
					characters[[next]] === "\"", stringEnd[characters, next],
					characters[[next]] === "(" && next < Length[characters] && characters[[next + 1]] === "*", next + 2,
					characters[[next]] === "\\" && next < Length[characters] && !MemberQ[{"[", ":"}, characters[[next + 1]]], If[next > at + 2, next, next + 2],
					True, With[{lexed = lexedCodes[paddedCodes[ToCharacterCode[StringJoin[Drop[characters, next - 1]]]]]}, next - 1 + Which[
						tokenKind[lexed, 1] === $tkOperator && tokenOperator[lexed, 1] === $fastGet && tokenCount[lexed] > 1 && tokenKind[lexed, 2] === $tkFile,
							tokenEnd[lexed, 2],
						MemberQ[{$tkName, $tkBlank, $tkInteger, $tkReal, $tkString, $tkSlot, $tkOut, $tkOpenParen, $tkOpenCurly, $tkOpenAssociation}, tokenKind[lexed, 1]] ||
							tokenKind[lexed, 1] === $tkOperator && (KeyExistsQ[$fastPrefixTable, tokenOperator[lexed, 1]] || tokenOperator[lexed, 1] === $fastQuestion),
							tokenEnd[lexed, 1],
						True,
							1
					]]
				], False}, linearStop];
				{at + 2, pieces, pending}
		]
	]
]
linearEscapeStep[_List, at_Integer, op : "^" | "_" | "%" | "&" | "+" | "/" | "@", pieces_List, text_String] :=
	{at + 2, {{"Op", op, at}, textFlushed[{at, pieces, text}]}, ""}
linearEscapeStep[_List, at_Integer, "`", pieces_List, text_String] := {at + 2, {{"Form"}, textFlushed[{at, pieces, text}]}, ""}
linearEscapeStep[characters_List, at_Integer, "*", pieces_List, text_String] := With[{star = linearStar[characters, at + 2]},
	{Last[star], {{"Box", First[star]}, textFlushed[{at, pieces, text}]}, ""}
]
linearEscapeStep[_List, at_Integer, " ", pieces_List, text_String] := {at + 2, {{"Box", " "}, textFlushed[{at, pieces, text}]}, ""}
linearEscapeStep[_List, at_Integer, "t", pieces_List, text_String] := {at + 2, {{"Box", "\t"}, textFlushed[{at, pieces, text}]}, ""}
linearEscapeStep[_List, at_Integer, "n", pieces_List, text_String] := {at + 2, {{"Box", "\n"}, textFlushed[{at, pieces, text}]}, ""}
linearEscapeStep[_List, at_Integer, c_String, pieces_List, text_String] := {at + 2, pieces, text <> "\\" <> c}

(* where the group whose text begins at from closes: {past its \), how many \( are left open} *)
groupClose::usage = "groupClose[characters, from] gives {where reading goes on after the \\) that closes the group from from on, how \
many groups are left open there}."
groupClose[characters_List, from_Integer] := Rest @ NestWhile[groupScanStep, {characters, from, 1}, scanOnQ[#] && Last[#] > 0 &]

groupScanStep::usage = "groupScanStep[{characters, at, depth}] gives the scan's place and the depth of the groups after the character, or \
the escape, at at."
groupScanStep[{characters_List, at_Integer, depth_Integer}] /; characters[[at]] === "\\" && at < Length[characters] :=
	{characters, at + 2, depth + Switch[characters[[at + 1]], "(", 1, ")", -1, _, 0]}
groupScanStep[{characters_List, at_Integer, depth_Integer}] /; characters[[at]] === "\"" := {characters, stringEnd[characters, at], depth}
groupScanStep[{characters_List, at_Integer, depth_Integer}] := {characters, at + 1, depth}

(* a string in a group's text, its \( and \) its own characters *)
stringEnd::usage = "stringEnd[characters, from] gives the place past the string whose quote is at from, or past the characters where it \
is not closed."
stringEnd[characters_List, from_Integer] :=
	Min[Length[characters] + 1, 1 + Last @ NestWhile[stringScanStep, {characters, from + 1}, scanOnQ[#] && First[#][[Last[#]]] =!= "\"" &]]

(* \* and the input after it, a string or a name and the brackets after it: the boxes it gives, held
	where they are no string, and where the text goes on. Blanks and line breaks may come between
	them, as a notebook's code saves a graphic, \!\(\* and GraphicsBox[...] on the next line
	[WL 15.0.0]. *)
linearStar::usage = "linearStar[characters, from] gives {the boxes of the input after a \\* from from on, where the text goes on}."
linearStar[characters_List, start_Integer] := With[{from = start + LengthWhile[Drop[characters, start - 1], MemberQ[{" ", "\t", "\n", "\r"}, #] &]},
	{end = starEnd[characters, from]},
	starStop[characters, from, end];
	{starBoxes[StringJoin[Take[characters, {from, end - 1}]]], end}
]

(* Other input after a \* stops reading at its first token, a name's at the token after it, and the
	group's \) after nothing, or after a name, as an escape read outside linear syntax, as a \ after
	a name is [WL 15.0.0]. *)
starStop::usage = "starStop[characters, from, end] says to linearStop where reading stops at the input of a \\* from from to before end, \
where it is no string and no name with its brackets."
starStop[characters_List, from_Integer, _Integer] /; from > Length[characters] := Sow[{from, from + 2, True}, linearStop]
starStop[characters_List, from_Integer, end_Integer] /; characters[[from]] === "\"" || (starNameQ[characters[[from]]] && end > linearTokenEnd[characters, from]) :=
	Null
starStop[characters_List, from_Integer, _Integer] /; starNameQ[characters[[from]]] := With[{next = linearTokenEnd[characters, from]},
	{at = next + LengthWhile[Drop[characters, next - 1], # === " " &]},
	Sow[
		Which[
			at > Length[characters], {at, at + 2, True},
			characters[[at]] === "\\" && at < Length[characters], {at, at + 2, True},
			True, {at, linearTokenEnd[characters, at], False}
		],
		linearStop
	]
]
starStop[characters_List, from_Integer, _Integer] := Sow[
	{from, If[characters[[from]] === "\\" && from < Length[characters], from + 2, linearTokenEnd[characters, from]], False},
	linearStop
]

starNameQ::usage = "starNameQ[c] is True for a character that begins a name: a letter, $ or `."
starNameQ[c_String] := LetterQ[c] || c === "$" || c === "`"

linearTokenEnd::usage = "linearTokenEnd[characters, from] gives the place past the letters, digits, $ and ` from from on, or past the one character \
there where none is one."
linearTokenEnd[characters_List, from_Integer] := from + Max[1, LengthWhile[Drop[characters, from - 1], LetterQ[#] || DigitQ[#] || # === "$" || # === "`" &]]

starEnd::usage = "starEnd[characters, from] gives where the input of a \\* from from on ends: past a string, or past a name and the \
brackets right after it, the text after them boxes again [WL 15.0.0]."
starEnd[characters_List, from_Integer] /; from <= Length[characters] && characters[[from]] === "\"" :=
	1 + Last @ NestWhile[stringScanStep, {characters, from + 1}, scanOnQ[#] && First[#][[Last[#]]] =!= "\"" &]
starEnd[characters_List, from_Integer] := With[{next = from + LengthWhile[Drop[characters, from - 1], LetterQ[#] || DigitQ[#] || # === "$" || # === "`" &]},
	If[next <= Length[characters] && characters[[next]] === "[", bracketsEnd[characters, next], next]
]

stringScanStep::usage = "stringScanStep[{characters, at}] gives the scan's place past the character at at of a string, or the escape there."
stringScanStep[{characters_List, at_Integer}] := {characters, at + If[characters[[at]] === "\\", 2, 1]}

bracketsEnd::usage = "bracketsEnd[characters, from] gives where the brackets that open at from close, strings in them read whole."
bracketsEnd[characters_List, from_Integer] := Part[
	NestWhile[bracketScanStep, bracketScanStep[{characters, from, 0, False}], scanOnQ[#] && (Last[#] || #[[3]] =!= 0) &],
	2
]

bracketScanStep::usage = "bracketScanStep[{characters, at, depth, quoted}] gives the scan's place, the depth of the brackets and whether \
it is in a string, after the character at at."
bracketScanStep[{characters_List, at_Integer, depth_Integer, True}] :=
	{characters, at + If[characters[[at]] === "\\", 2, 1], depth, characters[[at]] =!= "\""}
bracketScanStep[{characters_List, at_Integer, depth_Integer, False}] := Switch[characters[[at]],
	"\"",
		{characters, at + 1, depth, True},
	"[",
		{characters, at + 1, depth + 1, False},
	"]",
		{characters, at + 1, depth - 1, False},
	_,
		{characters, at + 1, depth, False}
]

starBoxes::usage = "starBoxes[text] gives the boxes of the input text of a \\*: a string it reads as, held input, else the text."
starBoxes[text_String] := Replace[WolframLanguageHeld[text], {
	{HoldComplete[x_String]} :> x,
	{held_HoldComplete} :> linearInput[held],
	_ :> text
}]

(* the form before a \`: the symbol a name names, else its boxes *)
linearForm::usage = "linearForm[pieces] gives the form the pieces before a \\` name, StandardForm where they are blank."
linearForm[pieces_List] := With[{boxes = linearRow[pieces]},
	Which[
		StringQ[boxes] && StringMatchQ[boxes, WhitespaceCharacter ...], StandardForm,
		StringQ[boxes] && StringMatchQ[boxes, (LetterCharacter | "$") ~~ (WordCharacter | "$" | "`") ...],
			Replace[WolframLanguageHeld[boxes], {{HoldComplete[x_Symbol]} :> linearInput[HoldComplete[x]], _ :> boxes}],
		True, boxes
	]
]

(* the boxes of a row's pieces: its box operators folded, inside each bracket first, then the rest *)
linearRow::usage = "linearRow[pieces] gives the boxes of the row of the pieces."
linearRow[pieces_List] := linearPlain @ linearFoldBrackets @ Catenate[linearRowTokens /@ pieces]

linearRowTokens::usage = "linearRowTokens[piece] gives the tokens of a text piece, and any other piece itself."
linearRowTokens[{"Text", text_String}] := linearTextTokens[text]
linearRowTokens[piece_List] := {piece}

(* the tokens of a row's text, {"Tok", text, kind, the whitespace before it}, by the lexer *)
linearTextTokens::usage = "linearTextTokens[t] gives the tokens of the text t, {\"Tok\", text, kind, the whitespace before it}."
linearTextTokens[t_String] := With[{codes = ToCharacterCode[t]},
	textTokens[t, codes, lexedCodes[paddedCodes[codes]]]
]

textTokens::usage = "textTokens[t, codes, lexed] gives the tokens of the text t of the codes, by the lexer's tokens lexed of them."
textTokens[t_String, _List, lexed_List] /; lexerStatus[lexed] =!= 0 := If[StringTrim[t] === "", {}, {{"Tok", StringTrim[t], 1, If[StringStartsQ[t, " "], " ", ""]}}]
textTokens[_String, codes_List, lexed_List] := Table[
	{
		"Tok",
		FromCharacterCode @ Take[codes, {tokenStart[lexed, t], tokenEnd[lexed, t] - 1}],
		tokenKind[lexed, t],
		FromCharacterCode @ Take[codes, {If[t === 1, 1, tokenEnd[lexed, t - 1]], tokenStart[lexed, t] - 1}]
	},
	{t, tokenCount[lexed] - 1}
]

(* the kinds of token that open and close a bracket, and those of an atom *)
$linearOpenKinds = {10, 12, 14, 16}
$linearCloseKinds = {11, 13, 15, 17}
$linearAtomKinds = {1, 2, 3, 4, 5, 6, 7, 8, 19}

(* the level a prefix operator token binds its operand at, None for any other token: an integral's,
	and \[PartialD]'s, which the concrete grammar does not read, \[Del]'s [WL 15.0.0] *)
linearPrefixLevel::usage = "linearPrefixLevel[token] gives the level a prefix operator token binds its operand at, or None."
linearPrefixLevel[{"Tok", t_String, 9, _String}] := With[{op = tokenOperator[lexedCodes[paddedCodes[ToCharacterCode[t]]], 1]},
	Which[
		KeyExistsQ[$fastPrefixTable, op], $fastPrefixTable[op][[1]],
		KeyExistsQ[$fastIntegralTable, op], $integralPrecedence,
		op === fastLongOp["PartialD"], $fastPrefixTable[fastLongOp["Del"]][[1]],
		True, None
	]
]
linearPrefixLevel[_] := None

linearOpenerQ::usage = "linearOpenerQ[token] is True for a token that opens a bracket."
linearOpenerQ[{"Tok", _String, kind_Integer, _String}] := MemberQ[$linearOpenKinds, kind]
linearOpenerQ[_] := False

linearCloserQ::usage = "linearCloserQ[token] is True for a token that closes a bracket."
linearCloserQ[{"Tok", _String, kind_Integer, _String}] := MemberQ[$linearCloseKinds, kind]
linearCloserQ[_] := False

(* where the bracket that token i of ts opens closes, or the last token *)
linearClose::usage = "linearClose[ts, i] gives the token of ts that closes the bracket token i opens, or the last token."
linearClose[ts_List, i_Integer] := Replace[
	FirstPosition[Accumulate[Boole[linearOpenerQ[#]] - Boole[linearCloserQ[#]] & /@ Drop[ts, i - 1]], 0, {Length[ts] - i + 1}],
	{k_Integer} :> i + k - 1
]

(* the last token of the operand from token i on: an atom, a bracketed group or a box, then the
	brackets of its calls; i - 1 where none begins there *)
linearPrimaryEnd::usage = "linearPrimaryEnd[ts, i] gives the last token of the operand that begins at token i of ts, or i - 1 where \
none does."
linearPrimaryEnd[ts_List, i_Integer] := Replace[linearOperandEnd[ts, i], {None :> i - 1, end_Integer :> linearCallsEnd[ts, end]}]

linearOperandEnd::usage = "linearOperandEnd[ts, i] gives the last token of the atom, the bracketed group or the box at token i of ts, or \
None."
linearOperandEnd[ts_List, i_Integer] /; i > Length[ts] := None
linearOperandEnd[ts_List, i_Integer] /; MatchQ[ts[[i]], {"Box", _}] := i
linearOperandEnd[ts_List, i_Integer] /; MatchQ[ts[[i]], {"Tok", _String, kind_Integer /; MemberQ[$linearAtomKinds, kind], _String}] :=
	Last @ NestWhile[{First[#], Last[#] + 1} &, {ts, i}, atomGoesOnQ]
linearOperandEnd[ts_List, i_Integer] /; MatchQ[ts[[i]], {"Tok", _String, 10 | 14 | 16, _String}] := linearClose[ts, i]
linearOperandEnd[_List, _Integer] := None

atomGoesOnQ::usage = "atomGoesOnQ[{ts, i}] is True where the atom that token i of ts ends goes on with the name or the blank that touches it."
atomGoesOnQ[{ts_List, i_Integer}] := And[
	i < Length[ts],
	MatchQ[ts[[i + 1]], {"Tok", _String, 1 | 2, ""}],
	!MatchQ[ts[[i]], {"Tok", _String, 3 | 4, _String}]
]

linearCallsEnd::usage = "linearCallsEnd[ts, end] gives the last token of the brackets of the calls after token end of ts, or end."
linearCallsEnd[ts_List, end_Integer] := Last @ NestWhile[{First[#], linearClose[First[#], Last[#] + 1]} &, {ts, end}, callGoesOnQ]

callGoesOnQ::usage = "callGoesOnQ[{ts, end}] is True where the brackets of a call open after token end of ts."
callGoesOnQ[{ts_List, end_Integer}] := end < Length[ts] && MatchQ[ts[[end + 1]], {"Tok", _String, 12, _String}]

(* the box operators inside each bracket folded, then those around them *)
linearFoldBrackets::usage = "linearFoldBrackets[ts] gives the tokens and boxes of ts, the box operators inside each bracket folded, then \
those around them."
linearFoldBrackets[ts_List] := linearFold @ Catenate @ Reverse @ linkedItems @ Last @ NestWhile[bracketsStep, {ts, 1, {}}, scanOnQ]

bracketsStep::usage = "bracketsStep[{ts, i, parts}] gives the place after token i of ts, a bracket's whole, and the parts read, a linked \
list, with its own."
bracketsStep[{ts_List, i_Integer, parts_List}] /; linearOpenerQ[ts[[i]]] := With[{j = linearClose[ts, i]},
	{ts, j + 1, {Prepend[bracketInside[ts, i, j], ts[[i]]], parts}}
]
bracketsStep[{ts_List, i_Integer, parts_List}] := {ts, i + 1, {{ts[[i]]}, parts}}

bracketInside::usage = "bracketInside[ts, i, j] gives the tokens of the bracket from token i to token j of ts after its opener, folded."
bracketInside[ts_List, i_Integer, j_Integer] /; j > i && linearCloserQ[ts[[j]]] := Append[linearFoldBrackets[Take[ts, {i + 1, j - 1}]], ts[[j]]]
bracketInside[ts_List, i_Integer, j_Integer] := linearFoldBrackets[Take[ts, {i + 1, j}]]

(* The box operators of a row folded into the boxes they build, read by precedence with the
	operators of its text: \/ binds as / does, \^ as ^, the root \@ as the prefix \[Sqrt], \_
	tighter than any operator but ::, and \& and \+ tighter still. A \% after the operand of \^,
	\_, \& or \+, or of a root, gives it its third box, read at its own level, and one after none
	stops reading there. An operator right before a box operator that takes the boxes before it is
	its operand, but for one that ends an operand after one, and \@ there is the character \:f7c2
	[WL 15.0.0]. *)
linearFold::usage = "linearFold[ts] gives the tokens and boxes of the row ts, its box operators folded into the boxes they build."
linearFold[ts_List] := Catenate @ Reverse @ linkedItems @ Last @ NestWhile[foldStep, {ts, 1, {}}, scanOnQ]

foldStep::usage = "foldStep[{ts, i, items}] gives the place after the expression, or the token, at token i of ts, and the items read, \
a linked list, with its own."
foldStep[{ts_List, i_Integer, items_List}] := With[{read = linearExpression[ts, i, 0]},
	Which[
		Last[read] > i, {ts, Last[read], {First[read], items}},
		linearOpQ[ts, i, "%"], Sow[{ts[[i, 3]], ts[[i, 3]] + 2, False}, linearStop]; {ts, i + 1, items},
		True, {ts, i + 1, {{ts[[i]]}, items}}
	]
]

linearOpQ::usage = "linearOpQ[ts, i, o] is True where token i of ts is the box operator o."
linearOpQ[ts_List, i_Integer, o_String] := i <= Length[ts] && MatchQ[ts[[i]], {"Op", o, _}]

linearLeafQ::usage = "linearLeafQ[ts, i] is True where token i of ts is an operator, or \\@, right before a box operator that takes the \
boxes before it."
linearLeafQ[ts_List, i_Integer] :=
	i < Length[ts] && MatchQ[ts[[i]], {"Tok", _String, 9, _String} | {"Op", "@", _}] && MatchQ[ts[[i + 1]], {"Op", Except["@"], _}]

linearOperandBoxes::usage = "linearOperandBoxes[items] gives the boxes of the operand items of a box operator: an operator's text, else \
their row."
linearOperandBoxes[{{"Tok", t_String, 9, _String}}] := linearLeaf[t]
linearOperandBoxes[items_List] := linearPlain[items]

linearExpression::usage = "linearExpression[ts, i, min] gives {the tokens and boxes of the expression from token i of ts on, of the \
operators that bind tighter than the level min, the place after it}."
linearExpression[ts_List, i_Integer, min_] := FixedPoint[linearLed[ts, #, min] &, linearNud[ts, i]]

(* the operand at token i: an operator before a box operator, a root, a prefix operator and its
	operand, \[PartialD]'s a box, or an atom, a bracketed group or a box and the brackets of its
	calls, or none *)
linearNud::usage = "linearNud[ts, i] gives {the tokens and boxes of the operand that begins at token i of ts, the place after it}."
linearNud[ts_List, i_Integer] := With[{prefix = If[i <= Length[ts], linearPrefixLevel[ts[[i]]], None], root = $fastPrefixTable[fastLongOp["Sqrt"]][[1]]},
	Which[
		linearLeafQ[ts, i],
			{{If[MatchQ[ts[[i]], {"Op", __}], {"Box", "\:f7c2"}, ts[[i]]]}, i + 1},
		linearOpQ[ts, i, "@"],
			With[{x = linearExpression[ts, i + 1, root]},
				If[ linearOpQ[ts, Last[x], "%"],
					With[{n = linearExpression[ts, Last[x] + 1, root]}, {{{"Box", RadicalBox[linearPlain[First[x]], linearPlain[First[n]]]}}, Last[n]}],
					{{{"Box", SqrtBox[linearPlain[First[x]]]}}, Last[x]}
				]
			],
		prefix =!= None,
			With[{x = linearExpression[ts, i + 1, prefix]}, {
				If[ First[x] =!= {} && MemberQ[{"\\[PartialD]", "\:2202"}, ts[[i, 2]]],
					{{"Box", RowBox[{linearLeaf[ts[[i, 2]]], linearPlain[First[x]]}]}},
					Prepend[First[x], ts[[i]]]
				],
				Last[x]
			}],
		True,
			With[{end = linearPrimaryEnd[ts, i]}, {Take[ts, {i, end}], end + 1}]
	]
]

(* the expression before token j with the operator at j and its operand, where that binds tighter
	than the level min: a box operator, an operator of the text, a call, or a product *)
linearLed::usage = "linearLed[ts, {items, j}, min] gives {the tokens and boxes of the items before token j of ts, the operator at j \
and its operand, the place after them} where the operator binds tighter than the level min, else the same."
linearLed[ts_List, read : {l_List, j_Integer}, min_] := With[{sub = $codeParserPrecedence["ColonColon"] - 2},
	With[{spec = Which[
			j > Length[ts] || MatchQ[ts[[j]], {"Op", "%", _} | {"Tok", _String, 11 | 13 | 15 | 17 | 18, _String}], None,
			MatchQ[ts[[j]], {"Op", "/", _}], {$codeParserPrecedence["Slash"], "Fraction"},
			MatchQ[ts[[j]], {"Op", "^", _}], {$codeParserPrecedence["Caret"], "Script", SuperscriptBox, SubsuperscriptBox[#1, #3, #2] &},
			MatchQ[ts[[j]], {"Op", "_", _}], {sub, "Script", SubscriptBox, SubsuperscriptBox},
			MatchQ[ts[[j]], {"Op", "&", _}], {sub + 1, "Script", OverscriptBox, UnderoverscriptBox[#1, #3, #2] &},
			MatchQ[ts[[j]], {"Op", "+", _}], {sub + 1, "Script", UnderscriptBox, UnderoverscriptBox},
			MatchQ[ts[[j]], {"Tok", _String, 19, _String}], $fastConstructs["Derivative"],
			MatchQ[ts[[j]], {"Tok", _String, 12, _String}], $fastConstructs["Call"],
			True, Replace[
				If[MatchQ[ts[[j]], {"Tok", _String, 9, _String}], Lookup[$fastLedTable, tokenOperator[lexedCodes[paddedCodes[ToCharacterCode[ts[[j, 2]]]]], 1], None], None],
				led_ /; led === None || linearLeafQ[ts, j] && led[[2]] =!= "Postfix" :> {$fastConstructs["Implicit"][[1]], "Implicit"}
			]
		]},
		Which[
			spec === None || spec[[1]] <= min,
				read,
			spec[[2]] === "Fraction",
				With[{r = linearExpression[ts, j + 1, spec[[1]]]}, {{{"Box", FractionBox[linearOperandBoxes[l], linearOperandBoxes[First[r]]]}}, Last[r]}],
			spec[[2]] === "Script",
				With[{r = linearExpression[ts, j + 1, spec[[1]] - 1/2]},
					If[ linearOpQ[ts, Last[r], "%"],
						With[{s = linearExpression[ts, Last[r] + 1, spec[[1]]]},
							{{{"Box", spec[[4]][linearOperandBoxes[l], linearOperandBoxes[First[r]], linearOperandBoxes[First[s]]]}}, Last[s]}
						],
						{{{"Box", spec[[3]][linearOperandBoxes[l], linearOperandBoxes[First[r]]]}}, Last[r]}
					]
				],
			MemberQ[{"Postfix", "Derivative"}, spec[[2]]],
				{Append[l, ts[[j]]], j + 1},
			spec[[2]] === "Call",
				{Join[l, Take[ts, {j, linearClose[ts, j]}]], linearClose[ts, j] + 1},
			spec[[2]] === "Implicit",
				With[{r = linearExpression[ts, j, spec[[1]]]}, If[Last[r] > j, {Join[l, First[r]], Last[r]}, read]],
			True,
				With[{r = linearExpression[ts, j + 1, If[spec[[2]] === "InfixR", spec[[1]] - 1/2, spec[[1]]]]}, {Join[l, {ts[[j]]}, First[r]], Last[r]}]
		]
	]
]

(* the boxes of a row with no box operator left: its concrete syntax tree, the box of each name
	that stands for one in its place *)
linearPlain::usage = "linearPlain[ts] gives the boxes of the tokens and boxes ts, a row with no box operator left."
linearPlain[{}] := ""
linearPlain[{{"Box", boxes_}}] := boxes
linearPlain[ts_List] := With[{keys = MapIndexed[linearKey, ts]},
	{boxes = Association[Cases[Transpose[{keys, ts}], {key_String, {"Box", b_}} :> key -> b]]},
	linearItems @ DeleteCases[
		linearCST[#, boxes] & /@ Replace[Block[{$concreteTreeLoads = False}, WolframLanguageConcrete[StringJoin[MapThread[linearText, {keys, ts}]]]], CodeParser`ContainerNode[_, children_, _] :> children],
		Nothing
	]
]

linearKey::usage = "linearKey[item, {i}] gives the name that stands for the box item i of a row in its text, None for a token."
linearKey[{"Box", _}, {i_Integer}] := "zzLinearBox" <> ToString[i] <> "zz"
linearKey[_, _] := None

linearText::usage = "linearText[key, item] gives the text of an item of a row: a box's name, a token's whitespace and text."
linearText[key_String, _] := " " <> key <> " "
linearText[None, {"Tok", t_String, _Integer, before_String}] := before <> t

linearItems::usage = "linearItems[items] gives the boxes of a row's items: \"\" for none, one alone, more in a RowBox."
linearItems[{}] := ""
linearItems[{one_}] := one
linearItems[items_List] := RowBox[items]

(* a node of a concrete syntax tree as boxes: a call's brackets in its row, those left open too, a
	pattern's or a slot's leaves one string, whitespace other than spaces, tabs and newlines kept, an
	operand left out nothing [WL 15.0.0] *)
linearCST[CodeParser`LeafNode[kind_, t_String, _], boxes_] := Which[
	(MatchQ[kind, Whitespace | Token`Newline | Token`Comment] && StringMatchQ[t, (" " | "\t" | "\n" | "\r") ...]) ||
		StringStartsQ[ToString[kind], "Token`Fake`"] || t === "", Nothing,
	KeyExistsQ[boxes, t], boxes[t],
	kind === Token`LongName`Minus, "-",
	True, linearLeaf[t]
]
linearCST[CodeParser`CompoundNode[_, children_List, _], boxes_] := With[{parts = linearCST[#, boxes] & /@ children},
	If[AllTrue[parts, StringQ], StringJoin[parts], RowBox[parts]]
]
linearCST[CodeParser`CallNode[head_List, _[_, children_List, _], _], boxes_] :=
	RowBox[DeleteCases[Join[linearCST[#, boxes] & /@ head, linearCST[#, boxes] & /@ children], Nothing]]
linearCST[CodeParser`ErrorNode[_, t_String, _], _] := If[t === "", Nothing, linearLeaf[t]]
(* an integral's sign, and a sign of an integral with its limits after it, or of a sum or a product
	with its limits, takes the rest of its product as its operand, one box: \[Integral] f
	\[DifferentialD]x is RowBox[{"\[Integral]", RowBox[{"f", RowBox[{"\[DifferentialD]", "x"}]}]}],
	and in \[Integral] x \[DifferentialD]x \[Integral] y \[DifferentialD]y the second integral is
	the last factor of the first one's operand [WL 15.0.0] *)
linearCST[node : _[_, children_List, _], boxes_] := Module[{integralQ, signQ, item, items, nest, timesQ, row},
	integralQ = Function[n, MatchQ[n, (CodeParser`PrefixNode | CodeParser`PrefixBinaryNode)[h_, _List, _] /;
		MemberQ[Flatten[$longNameTable["Integrals"][[All, 2 ;; 3]]], h]]];
	signQ = Function[b, integralQ[b] || MatchQ[b,
		(SubscriptBox | SubsuperscriptBox)[Alternatives @@ Lookup[longNameCharacters[], $longNameTable["Integrals"][[All, 1]]], __] |
		(SubscriptBox | SuperscriptBox | SubsuperscriptBox | UnderscriptBox | OverscriptBox | UnderoverscriptBox)["\[Sum]" | "\[Product]", __]]];
	item = Function[n, If[integralQ[n], n, linearCST[n, boxes]]];
	items = Function[ns, DeleteCases[Catenate[Function[n, If[MatchQ[n, CodeParser`InfixNode[Times, _List, _]], item /@ n[[2]], {item[n]}]] /@ ns], Nothing]];
	nest = Function[list, Replace[FirstPosition[list, _?signQ, None, {1}, Heads -> False], {
		{p_} :> Append[Take[list, p - 1], With[{sign = If[integralQ[list[[p]]], linearCST[First[list[[p, 2]]], boxes], list[[p]]],
			operand = If[integralQ[list[[p]]], Join[items[Rest[list[[p, 2]]]], Drop[list, p]], Drop[list, p]]},
			If[operand === {}, sign, RowBox[{sign, linearItems[nest[operand]]}]]
		]],
		None -> list
	}]];
	timesQ = integralQ[node] || MatchQ[node, CodeParser`InfixNode[Times, _List, _]];
	row = If[timesQ, items[{node}], DeleteCases[linearCST[#, boxes] & /@ children, Nothing]];
	Which[timesQ && AnyTrue[row, signQ], linearItems[nest[row]], row === {}, Nothing, Length[row] === 1, row[[1]], True, RowBox[row]]
]

(* a token's text as a box: its long names their characters, <| and |> theirs *)
linearLeaf["<|"] = "\[LeftAssociation]"
linearLeaf["|>"] = "\[RightAssociation]"
linearLeaf[t_String] := If[StringFreeQ[t, "\\["], t,
	StringReplace[t, "\\[" ~~ name : (LetterCharacter | DigitCharacter) .. ~~ "]" /; KeyExistsQ[longNameCharacters[], name] :> longNameCharacters[][name]]
]

(* the file a name of << or >> gives: its long names and its \: and \.
	escapes decoded, another \ kept *)
fileValue[s_String] := If[StringFreeQ[s, "\\"], s, StringReplace[s, {
	"\\." ~~ digits : Repeated[HexadecimalCharacter, {2}] :> FromCharacterCode[FromDigits[digits, 16]],
	"\\:" ~~ digits : Repeated[HexadecimalCharacter, {4}] :> FromCharacterCode[FromDigits[digits, 16]],
	"\\[" ~~ name : (LetterCharacter | DigitCharacter) .. ~~ "]" /; KeyExistsQ[longNameCharacters[], name] :> longNameCharacters[][name]
}]]

expressions[xs_List] := Map[#["Expr"] &, xs]


(* ::Section:: *)
(*Long names the held grammar reads*)

(* the long-name operators of no ASCII operator's spellings: the infix ones
	but the invisible comma, which is a comma, and the prefix ones but the
	integrals, which are units of their own *)
$heldLongInfix := $heldLongInfix = Select[$longNameTable["Infix"], ! KeyExistsQ[$asciiLongNames, #[[1]]] && #[[3]] =!= CodeParser`Comma &]
$heldLongPrefix := $heldLongPrefix = Select[$longNameTable["Prefix"],
	! KeyExistsQ[$asciiLongNames, #[[1]]] && ! MemberQ[$longNameTable["Integrals"][[All, 1]], #[[1]]] &
]
$integralPrecedence := $integralPrecedence = First[Cases[$longNameTable["Prefix"], {"Integral", _, _, p_Integer, _} :> p]]

(* the heads and the forms of the long-name operators the kernel reads
	otherwise than CodeParser, by name, as the syntax declares them *)
$longOperatorHeads = Association[Apply[Rule, $syntax["longhead"], {1}]]
$longOperatorForms = Association[Apply[Rule, $syntax["longform"], {1}]]

(* the head the kernel gives a long-name operator: the one the syntax
	declares, else a relation's name and another's tag's, a tag Wolfram 15 has no symbol for being
	its name already *)
heldLongHead[row_List] := Lookup[$longOperatorHeads, row[[1]], Which[row[[3]] === CodeParser`InfixInequality, row[[1]], StringQ[row[[3]]], row[[3]], True, SymbolName[row[[3]]]]]

(* how the held grammar and the typed parser read a long-name infix operator
	of CodeParser's table: {precedence, fixity, head}, and the key of the chain
	one makes with others. A relation is of the relations' chain; one the
	syntax gives a form, of that form; an InfixNode a chain of its own head,
	\[Minus] in a sum's and \[Divides] in Divisible's, whose operands it
	reverses; a BinaryNode binary *)
heldLongInfixSpec[row_List] := With[{head = heldLongHead[row], p = row[[4]], form = Lookup[$longOperatorForms, row[[1]], None]}, Which[
	row[[3]] === CodeParser`InfixInequality,
		{p, "InfixN", head, "Relation"},
	StringQ[form],
		{p, form, head},
	row[[2]] === "InfixNode",
		{p, "InfixN", head, head},
	True,
		{p, If[row[[5]] === "Right", "InfixR", "InfixL"], head}
]]

(* An integral as a notebook reads it: k signs of one kind, as \[Integral]\[Integral], and an operand
	whose factors end in k differentials, \[DifferentialD] x or \[CapitalDifferentialD] x, no other
	factor one and none in parentheses: head of the factors before them, 1 where there are none, and
	the k variables, the last first, so \[Integral]\[Integral] f \[DifferentialD]x \[DifferentialD]y
	is Integrate[f, y, x] and \[ContourIntegral] f \[DifferentialD]x ContourIntegral[f, x]; any other
	operand is no Wolfram Language. Held, from the expression, a product's differentials marked; as
	nodes, the standard tree's, of each sign in turn, of a Times node whose last operand is a
	differential's, which the call keeps. *)
integrandQ[k_Integer, f_Association] := Which[
	MatchQ[f["Expr"], HoldComplete[_?differentialHeadQ[_]]],
		k === 1,
	KeyExistsQ[f, "Differentials"],
		With[{d = f["Differentials"]}, With[{n = LengthWhile[Reverse[d], TrueQ]}, n === k && FreeQ[Drop[d, -n], True]]],
	True,
		False
]
integrandQ[_Integer, _] := True
integralOf[alg_, head_String, f_Association, k_Integer] := held[integralHeld[head, f["Expr"], k]]
integralOf[alg_, head_String, f_, k_Integer] := Nest[integralNode[alg, head, #] &, f, k]
integralHeld[head_String, e_HoldComplete, k_Integer] := With[{factors = Replace[e, {
		HoldComplete[t_[fs___]] /; MatchQ[Unevaluated[t], Times] :> List @@ (HoldComplete /@ HoldComplete[fs]),
		_ :> {e}
}]},
	With[{rest = Drop[factors, -k], vars = Replace[Take[factors, -k], HoldComplete[_[x_]] :> HoldComplete[x], {1}]},
		symbolCall[head, Join[{Switch[Length[rest], 0, HoldComplete[1], 1, First[rest], _, symbolCall["Times", rest]]}, Reverse[vars]]]
	]
]
integralNode[alg_, head_String, f_] := Replace[f, {
	PrefixNode["DifferentialD" | "CapitalDifferentialD", _, _] :> alg["Call"][alg["Leaf"]["Symbol", "Integrate"], {alg["Leaf"]["Integer", "1"], f}],
	InfixNode["Times", {g__, d : PrefixNode["DifferentialD" | "CapitalDifferentialD", _, _]}, _] :>
		alg["Call"][alg["Leaf"]["Symbol", "Integrate"], {Replace[{g}, {{one_} :> one, factors_ :> alg["Infix"]["Times", factors]}], d}],
	_ :> alg["Prefix"][If[head === "Integrate", "Integral", head], f]
}]

SetAttributes[differentialHeadQ, HoldFirst]
differentialHeadQ[d_] := MatchQ[Unevaluated[d], DifferentialD | CapitalDifferentialD]

(* A chain of relations as the kernel reads it: one of a single relation
	that relation of the operands, of the vector ones of their list; one of
	several Inequality, or VectorInequality once a vector relation is among
	them, a chain of relations of the one kind and then of the other made
	one operand of what follows. *)
$vectorRelations = <|"VectorLess" -> True, "VectorGreater" -> True, "VectorLessEqual" -> True, "VectorGreaterEqual" -> True|>
$neutralRelations = <|"Equal" -> True, "Unequal" -> True, "Less" -> True, "Greater" -> True, "LessEqual" -> True, "GreaterEqual" -> True|>
vectorAffinity[head_String] := Which[KeyExistsQ[$vectorRelations, head], True, KeyExistsQ[$neutralRelations, head], None, True, False]

relationValue::usage = "relationValue[alg, operands, heads] gives the chain of relations of the heads between the operands, built by the \
algebra alg."
relationValue[alg_, operands_List, heads_List] := relationOf[alg, Fold[relationStep[alg, #1, #2] &, {{First[operands]}, None}, Transpose[{heads, Rest[operands]}]]]

relationOf::usage = "relationOf[alg, {processed, affinity}] gives the relation of the operands and heads processed, built by alg."
relationOf[alg_, {processed_List, affinity_}] := simplifiedRelation[alg, processed, affinity]

relationStep::usage = "relationStep[alg, {processed, affinity}, {head, operand}] gives the operands and heads after the head and its \
operand, a chain of the other kind of relation made one operand, and the affinity of the chain."
relationStep[alg_, {processed_List, affinity_}, {head_String, operand_}] := With[{a = vectorAffinity[head]},
	{
		If[a =!= None && affinity =!= None && a =!= affinity,
			{simplifiedRelation[alg, processed, affinity], head, operand},
			Join[processed, {head, operand}]
		],
		If[a =!= None, a, affinity]
	}
]

simplifiedRelation[alg_, processed_List, affinity_] := With[{rators = processed[[2 ;; -2 ;; 2]], rands = processed[[1 ;; -1 ;; 2]]},
	Which[
		Length[Union[rators]] === 1 && KeyExistsQ[$vectorRelations, First[rators]],
			alg["Call"][alg["Leaf"]["Symbol", First[rators]], {alg["Group"]["List", rands]}],
		Length[Union[rators]] === 1,
			alg["Infix"][First[rators], rands],
		affinity === True,
			alg["Call"][alg["Leaf"]["Symbol", "Developer`VectorInequality"], Riffle[rands, alg["Leaf"]["Symbol", #] & /@ rators]],
		True,
			alg["Infix"]["Inequality", Riffle[rands, alg["Leaf"]["Symbol", #] & /@ rators]]
	]
]

(* a/b is Times[a, Power[b, -1]] *)
binaryHeld["Divide", l_, r_] := symbolCall["Times", {l, symbolCall["Power", {r, HoldComplete[-1]}]}]
binaryHeld[op_String, l_, r_] := symbolCall[op, {l, r}]

WolframLanguageSemantic = <|
	"Leaf"    -> Function[{kind, s}, heldLeaf[kind, s]],
	(* a unary plus stays a call of Plus, as a notebook reads it *)
	"Prefix"  -> Function[{op, x}, If[op === "Minus", held[negated[x]], held[symbolCall[op, {x["Expr"]}]]]],
	"Postfix" -> Function[{x, op}, held[symbolCall[op, {x["Expr"]}]]],
	"Binary"  -> Function[{op, l, r}, held[binaryHeld[op, l["Expr"], r["Expr"]]]],
	(* a product marks which of its factors are differentials, none in parentheses, for an integral *)
	"Infix"   -> Function[{op, xs}, If[op === "Times",
		Append[held[symbolCall[op, expressions[xs]]], "Differentials" -> Map[! TrueQ[#["Paren"]] && MatchQ[#["Expr"], HoldComplete[_?differentialHeadQ[_]]] &, xs]],
		held[symbolCall[op, expressions[xs]]]
	]],
	"Ternary" -> Function[{op, a, b, c}, held[symbolCall[op, expressions[{a, b, c}]]]],
	"Call"    -> Function[{h, args}, held[heldCall[h["Expr"], expressions[args]]]],
	(* parentheses make a number literal no longer one, so that -(2) is Times[-1, 2], as a notebook
		reads it *)
	"Group"   -> Function[{kind, xs}, If[kind === "Paren",
		Append[First[xs], {"Literal" -> False, "Paren" -> True}],
		held[symbolCall[kind, expressions[xs]]]
	]]
|>

(* ::Section:: *)
(*The concrete syntax tree*)

(* The tree CodeParser`CodeConcreteParse gives: CodeParser's nodes, each
	operator named by its tag and its token, and every character of the
	source in a leaf, whitespace, newlines and comments among them. Trivia
	sits in the smallest node around it. A value read here is item[node,
	the trivia after it]; a node made of values holds each one's trivia
	after it, but for the last's, which follows the node. A token for what
	was left out (Token`Fake`ImplicitNull, ...) comes after the trivia
	before it.

	What is not Wolfram Language reads as CodeParser reads it, and nothing
	fails: an operand left out is Token`Error`ExpectedOperand, a group not
	closed a GroupMissingCloserNode, a closer that closes no group around it
	Token`Error`UnexpectedCloser, text that is no token an ErrorNode of the
	kind CodeParser gives it, and a ~ without its second ~, a /: without its
	= and a : after what is neither a name nor a pattern a SyntaxErrorNode.
	An error token is the whole of an expression it begins. *)

kids[item[node_, trivia_List]] := Prepend[trivia, node]

(* head[tag, children], the node of the value last its last child *)
concreteNode[head_, tag_, children_List, item[node_, trivia_List]] := item[head[tag, Append[children, node], <||>], trivia]

(* first, then each step[gap, operator, operand]: the trivia before the
	operator that its operand's own does not cover, the operator's leaves,
	the operand *)
stepsItem[head_, tag_, first_item, steps_List] := With[{n = Length[steps]},
	concreteNode[head, tag,
		Join[kids[first], Catenate[Table[Join[steps[[i, 1]], steps[[i, 2]], If[i < n, kids[steps[[i, 3]]], {}]], {i, n}]]],
		steps[[n, 3]]
	]
]

concreteLeaf[kind_, s_String] := CodeParser`LeafNode[kind, s, <||>]

implicitItem[token_] := item[concreteLeaf[token, ""], {}]

errorItem[token_] := item[CodeParser`ErrorNode[token, "", <||>], {}]

errorTokenItem[token_, s_String, trivia_List] := item[CodeParser`ErrorNode[token, s, <||>], trivia]

(* an error token of the source, which no operator takes for its left operand *)
finalOperandQ[item[node_, _]] := errorTokenQ[node]
finalOperandQ[_] := False

errorTokenQ[CodeParser`ErrorNode[token_, _, _]] := ! MatchQ[token, Token`Error`ExpectedOperand | Token`Error`PrefixImplicitNull]
errorTokenQ[_] := False

(* commas after an error token, which takes none *)
commaAfterErrorQ[item[CodeParser`InfixNode[CodeParser`Comma, {first_, ___}, _], _]] := errorTokenQ[first]
commaAfterErrorQ[_] := False

(* CodeParser names a token by its characters, -> Token`MinusGreater, and
	a long name or its character by the name, Token`LongName`Rule *)
$tokenCharacterNames = Association[Apply[Rule, Partition[Catenate[$syntax["character"]], 2], {1}]]

tokenSymbol[s_String] := tokenSymbol[s] = Symbol["Token`" <> Which[
	StringStartsQ[s, "\\["],
		"LongName`" <> StringTake[s, {3, -2}],
	StringLength[s] === 1 && ! KeyExistsQ[$tokenCharacterNames, s],
		"LongName`" <> CharacterName[s],
	True,
		StringJoin[Lookup[$tokenCharacterNames, Characters[s]]]
]]

tokenLeaf[s_String] := concreteLeaf[tokenSymbol[s], s]

(* the long names of ASCII operators, which their specs read *)
$asciiLongNames := $asciiLongNames = AssociationThread[StringTake[$operatorLongNames, {3, -2}] -> True]

(* =. is = then ., trivia between; ?? is a token of its own, and so is a
	comment's closer outside a comment, an error token *)
$concreteSpellings = Join[DeleteCases[$operatorSpellings, "=."], {"??", "*)"}]

(* a . or a ` makes a real, an exponent below 0 on an integer a rational *)
concreteNumberKind[s_String] := Which[StringContainsQ[s, "." | "`"], Real, StringContainsQ[s, "*^-"], Rational, True, Integer]

(* ::Section:: *)
(*Concrete tokens*)

$languagesDirectory = DirectoryName[$InputFileName]

(* The long names of the Wolfram Language, as CodeParser lists them
	(Resources/Generated/LongNames.wl of the CodeParser paclet,
	github.com/WolframResearch/codeparser, MIT), read at their first use. *)
$longNames := $longNames = Association[Thread[DeleteCases[Get[FileNameJoin[{$languagesDirectory, "LongNames.wl"}]], Nothing] -> True]]

(* How CodeParser reads each long name that is not a letter
	(Languages/LongNameOperators.wl, recorded from Wolfram 15 by
	dev/freeze-longnames.wls), read at its first use: the operators, the
	brackets, the integrals, whitespace, newlines and the tokens it does not
	read. *)
$longNameTable := $longNameTable = Get[FileNameJoin[{$languagesDirectory, "LongNameOperators.wl"}]]

(* a long name's spellings: \[Name], and its character. DeleteCases here and
	below, not DeleteMissing, whose first use loads the paclet GeneralUtilities:
	a kernel that reads its files with this parser cannot read them while it is
	reading a text. *)
longNameSpellings[name_String] := DeleteCases[{"\\[" <> name <> "]", Lookup[$longNameTable["Characters"], name, Missing[]]}, _Missing]

$nonLetterNames := $nonLetterNames = AssociationThread[Union[StringTake[$operatorLongNames, {3, -2}],
	Catenate[Lookup[$longNameTable, {"Infix", "Prefix", "Postfix"}]][[All, 1]], Flatten[$longNameTable["Groups"][[All, {1, 2}]]],
	$longNameTable["Integrals"][[All, 1]], $longNameTable["Whitespace"], $longNameTable["Newlines"], $longNameTable["Unsupported"]
] -> True
]
$nonLetterCharacters := $nonLetterCharacters = AssociationThread[Union[$operatorCharacters,
	DeleteCases[Lookup[$longNameTable["Characters"], Keys[$nonLetterNames], Missing[]], _Missing]
] -> True
]

(* a long name that is a letter: the language's, and none of those *)
letterNameQ[s_String] := With[{n = StringTake[s, {3, -2}]}, KeyExistsQ[$longNames, n] && ! KeyExistsQ[$nonLetterNames, n]]

(* a character past ASCII that is a letter: no operator's, bracket's or whitespace's *)
concreteNameCharacterQ[c_String] := nameCharacterQ[c] && ! KeyExistsQ[$nonLetterCharacters, c]

(* a long name that a notebook reads as a letter: one CodeParser reads as a letter, and no space *)
heldLetterNameQ[s_String] := letterNameQ[s] && ! MemberQ[$spaceNames, StringTake[s, {3, -2}]]

(* The tokens the concrete reader takes, the syntax's rules of their names, which
	WolframLanguage.ebnf gives and syntaxToken makes: a name; a name with a ` after it that no part
	follows, CodeParser's Token`Error`ExpectedLetterlike; a number's text, as
	far as a number could go; a string and a comment the source does not close; and a \ that begins
	no letter, CodeParser's Token`Error`UnhandledCharacter. *)
$concreteName := syntaxToken["concrete_name"]
$letterlikeError := syntaxToken["letterlike_error"]
$numberText := syntaxToken["number_text"]
$unterminatedString := syntaxToken["unterminated_string"]
$unterminatedComment := syntaxToken["unterminated_comment"]
$unhandledCharacter := syntaxToken["unhandled_character"]

(* A number's text is CodeParser's Token`Error`Number where its base is
	not 2 to 36, a digit is not one of the base's, or a ^^, a `` or a *^ has
	nothing after it. *)
numberTextValidQ::usage = "numberTextValidQ[s] is True where the number text s is no Token`Error`Number of CodeParser's."
numberTextValidQ[s_String] := With[{body = First[StringSplit[s, "*^", All]]},
	And[
		!StringContainsQ[s, "*^"] || StringMatchQ[Last[StringSplit[s, "*^", All]], RegularExpression["[-+]?[0-9]+"]],
		!(StringContainsQ[body, "``"] && Last[StringSplit[body, "``", All]] === ""),
		baseDigitsValidQ[First[StringSplit[body, "`", All]]]
	]
]

baseDigitsValidQ::usage = "baseDigitsValidQ[body] is True where the number text body has no base, or a base from 2 to 36 and digits after \
its ^^ that are all of the base."
baseDigitsValidQ[body_String] /; !StringContainsQ[body, "^^"] := True
baseDigitsValidQ[body_String] := With[{base = FromDigits[First[StringSplit[body, "^^", All]]], digits = StringDelete[Last[StringSplit[body, "^^", All]], "."]},
	2 <= base <= 36 && digits =!= "" && AllTrue[Characters[ToLowerCase[digits]], digitValue[#] < base &]
]

digitValue[c_String] := With[{n = First[ToCharacterCode[c]]}, If[n <= 57, n - 48, n - 87]]

(* a character that can begin a leaf, and one that can begin a name *)
leafStartQ[c_String] := StringContainsQ["_#%{<(\"`$\\.0123456789", c] || nameStartQ[c] || KeyExistsQ[$prefixOnlyCharacters, c]
nameStartQ[c_String] := c === "$" || c === "`" || c === "\\" || StringMatchQ[c, LetterCharacter] || concreteNameCharacterQ[c]

(* the long names that begin an operand and are no operator after one: the
	prefix operators that are not infix too, the openers of brackets and the
	integrals; and the characters among their spellings *)
$prefixOnlyNames := $prefixOnlyNames = Union[
	Complement[$longNameTable["Prefix"][[All, 1]], $longNameTable["Infix"][[All, 1]]], $longNameTable["Groups"][[All, 1]], $longNameTable["Integrals"][[All, 1]]
]
$prefixOnlyCharacters := $prefixOnlyCharacters = AssociationThread[DeleteCases[Lookup[$longNameTable["Characters"], $prefixOnlyNames, Missing[]], _Missing] -> True]
prefixOnlyStartQ[c_String] := c === "\\" || KeyExistsQ[$prefixOnlyCharacters, c]
(* a character that can begin a long name: a \ or one past ASCII *)
longNameStartQ[c_String] := c === "\\" || First[ToCharacterCode[c]] > 127

(* the spellings of the closers, each to the label a group it closes has in the scope *)
$closerLabels := $closerLabels = Join[<|"]" -> "]", ")" -> ")", "}" -> "}", "|>" -> "|>"|>,
	Association[Catenate[Map[Function[c, Thread[longNameSpellings[c] -> c]], Union[$longNameTable["Groups"][[All, 2]]]]]]
]
closerStartQ[c_String] := StringContainsQ["])}|\\", c] || KeyExistsQ[$closerLabels, c]

(* whitespace and newlines in long names, and their characters *)
$longWhitespace := $longWhitespace = Catenate[longNameSpellings /@ $longNameTable["Whitespace"]]
$longNewlines := $longNewlines = Catenate[longNameSpellings /@ $longNameTable["Newlines"]]
(* the long names a notebook reads as newlines, written out or as their characters: those
	CodeParser calls newlines but the ones the syntax declares spaces, the two discretionary
	separators *)
$heldNewlineNames := $heldNewlineNames = DeleteCases[$longNameTable["Newlines"], Alternatives @@ Catenate[$syntax["space"]]]
$heldNewlines := $heldNewlines = Catenate[longNameSpellings /@ $heldNewlineNames]
(* The long names a notebook reads as spaces, written out or as their characters: CodeParser's
	whitespace and those the syntax declares, \[COMPATIBILITYKanjiSpace] and the two discretionary
	separators, each character
	CodeParser gives one and the one the front end reads, \[AutoSpace]'s two among them. *)
$spaceNames := $spaceNames = Union[$longNameTable["Whitespace"], Catenate[$syntax["space"]]]
$spaceCharacters := $spaceCharacters = AssociationThread[
	Union[Lookup[$longNameTable["Characters"], $spaceNames, Nothing], Lookup[longNameCharacters[], $spaceNames, Nothing]] -> True
]
$heldSpaces := $heldSpaces = Join[Map["\\[" <> # <> "]" &, $spaceNames], Keys[$spaceCharacters]]
$lineTriviaStarts := $lineTriviaStarts = AssociationThread[Union[{" ", "\t", "(", "\\"}, Select[$longWhitespace, StringLength[#] === 1 &]] -> True]
$allTriviaStarts := $allTriviaStarts = Join[$lineTriviaStarts, AssociationThread[Union[{"\n", "\r"}, Select[$longNewlines, StringLength[#] === 1 &]] -> True]]
lineTriviaStartQ[c_String] := KeyExistsQ[$lineTriviaStarts, c]
allTriviaStartQ[c_String] := KeyExistsQ[$allTriviaStarts, c]

$blankHeads = <|"_" -> Blank, "__" -> BlankSequence, "___" -> BlankNullSequence|>
$patternBlankHeads = <|"_" -> CodeParser`PatternBlank, "__" -> CodeParser`PatternBlankSequence,
	"___" -> CodeParser`PatternBlankNullSequence, "_." -> CodeParser`PatternOptionalDefault
|>

(* x_h: the name, the underscores, the head; _. takes no head *)
blankNode[name_, underscores_String, head_] := With[{blank = If[MissingQ[head],
		tokenLeaf[underscores],
		CodeParser`CompoundNode[$blankHeads[underscores], {tokenLeaf[underscores], concreteLeaf[Symbol, head]}, <||>]
]},
	If[MissingQ[name], blank, CodeParser`CompoundNode[$patternBlankHeads[underscores], {concreteLeaf[Symbol, name], blank}, <||>]]
]

(* what a : makes an Optional of: a pattern; after anything else but a
	name it is a SyntaxErrorNode *)
patternLikeQ[item[node_, _]] := MatchQ[node,
	CodeParser`CompoundNode[CodeParser`PatternBlank | CodeParser`PatternBlankSequence | CodeParser`PatternBlankNullSequence | Blank | BlankSequence | BlankNullSequence, _, _] |
	CodeParser`LeafNode[Token`Under | Token`UnderUnder | Token`UnderUnderUnder, _, _] |
	CodeParser`BinaryNode[Pattern, _, _]
]

(* #, #2, #name, #"name", ##, ##2 *)
slotNode[hash_String, _Missing] := tokenLeaf[hash]
slotNode["#", s_String] := CodeParser`CompoundNode[Slot,
	{tokenLeaf["#"], concreteLeaf[If[StringMatchQ[s, DigitCharacter ..], Integer, String], s]}, <||>
]
slotNode["##", s_String] := CodeParser`CompoundNode[SlotSequence, {tokenLeaf["##"], concreteLeaf[Integer, s]}, <||>]

(* %, %3; %% and more are one token *)
outNode["%", _Missing] := tokenLeaf["%"]
outNode["%", s_String] := CodeParser`CompoundNode[Out, {tokenLeaf["%"], concreteLeaf[Integer, s]}, <||>]

(* ::Section:: *)
(*Groups*)

(* A group closed: a GroupNode. One its source leaves open, at the end of
	the source or at the closer of a group around it: a
	GroupMissingCloserNode, the trivia after its last child outside it, and
	marked to be read again if it is open at the end. *)
groupItem[tag_, open_String, lead_List, children_List, {"Closed", close_String, trivia_List}] :=
	item[CodeParser`GroupNode[tag, Join[{tokenLeaf[open]}, lead, Catenate[kids /@ children], {tokenLeaf[close]}], <||>], trivia]
groupItem[tag_, open_String, lead_List, children_List, {end_String}] :=
	With[{all = Join[{tokenLeaf[open]}, lead, Catenate[kids /@ children]]}, With[{n = trailingTriviaCount[all]},
		item[CodeParser`GroupMissingCloserNode[tag, Drop[all, -n], If[end === "End", <|unterminated -> True|>, <||>]], Take[all, -n]]
	]]

trailingTriviaCount::usage = "trailingTriviaCount[all] gives how many of the nodes all end in are whitespace, newlines or comments."
trailingTriviaCount[all_List] := LengthWhile[Reverse[all], triviaLeafQ]

triviaLeafQ[CodeParser`LeafNode[Whitespace | Token`Newline | Token`Comment, _, _]] := True
triviaLeafQ[_] := False

(* a ;; b ;; c: a middle left out is Token`Fake`ImplicitAll; a span the ;; after it begins makes
	the two a product, one InfixNode of Times for all the spans *)
spanItem[a_item, semis_item, middle_, third_, next_] := With[{
		span = stepsItem[If[MissingQ[third], CodeParser`BinaryNode, CodeParser`TernaryNode], Span, a,
			Join[{step[{}, kids[semis], If[MissingQ[middle], implicitItem[Token`Fake`ImplicitAll], middle]]}, If[MissingQ[third], {}, {third}]]
		]
},
	If[MissingQ[next], span, spanProduct[span, next]]
]

spanProduct[first_item, item[CodeParser`InfixNode[Times, children_List, _], trivia_List]] :=
	concreteNode[CodeParser`InfixNode, Times, Join[kids[first], {concreteLeaf[Token`Fake`ImplicitTimes, ""]}, Most[children]], item[Last[children], trivia]]
spanProduct[first_item, next_item] := stepsItem[CodeParser`InfixNode, Times, first, {step[{}, {concreteLeaf[Token`Fake`ImplicitTimes, ""]}, next]}]

(* the head of the node CodeParser makes of an operator of the syntax:
	its tag, or its head's System` symbol *)
concreteHead[row_Association] := Symbol[If[StringQ[row["Tag"]], row["Tag"], "System`" <> row["Head"]]]

(* The concrete expression parser: operands and postfix operators are
	followed by the trivia ws, other operators by wsAll; brackets hold
	expressions of nested. Outside brackets, a newline ends an expression
	where it can end, but for a chain of one operator (a + b, a; b, a::b,
	a == b, ...), the ~ ~ of a ~f~ b and the = of t /: lhs = rhs, which
	continue past it as CodeParser's do. <|"Expression" -> the parser,
	"Children" -> that of what a group or the source holds between its
	ends|>. *)
concreteParser[ws_, wsAll_, nested_] := Module[
	{operatorItem, op, postOp, symbolItem, blankItem, numberItem, stringItem, slotItem, outItem, fileItem, getItem,
	letterlikeItem, unterminatedStringItem, unterminatedCommentItem, unsupportedItem, unhandledItem, strayItem, expectedOperand,
	commentCloserItem, errorToken, leafAhead, productAhead, operandAhead, scopedCloser, strayCloser, children, groupEnd, group, commaStep, commaExpression,
	call, typeSpecifier, tag, colons, messageName, tilde, spanOperandItem, spanTail, spanStart,
	semiStep, compound, equalDot, unset, tagSet, put, patternOf, patternUnit, blankUnit, otherUnits, plainUnit, unit, errorUnits,
	binary, prefix, postfix, colonTaken, colonError, chain, flat, dotOperator, implicitTimes, inequality, plus, times, specs, table,
	expression, gap, patternRight, optionalRight, spanOperand, compoundOperand, tagLeft, tagRight, tildeOperand, tildeMiddle, spanStartCell,
	longOp, longPrefix, longPostfix, longBinary, longSpecs, longGroups, longCalls, groupOf, callOf, commaOperator, commaAhead,
	closerAhead, differentialAhead, integralItem, integrandOperand, implicitTimesFirst, prefixAhead, prefixedTable, postfixSpellingItem
	},

	patternRight = RecCell[]; spanOperand = RecCell[]; compoundOperand = RecCell[]; tagLeft = RecCell[]; tagRight = RecCell[];
	tildeOperand = RecCell[]; tildeMiddle = RecCell[]; spanStartCell = RecCell[]; integrandOperand = RecCell[]; prefixAhead = RecCell[];
	optionalRight = RecCell[];
	(* the trivia before a chain's later operator that its operand's own
		does not cover: none where an operand takes all trivia after it *)
	gap = If[ws === wsAll, ParseSucceed[{}], wsAll];

	(* an operator in any of its spellings, then the trivia w: item[token, trivia] *)
	operatorItem[s_String, w_] := ParseChoice @@ Map[
		Function[spelling, ParseAction[longest[spelling, $concreteSpellings] ~~ w, item[tokenLeaf[#1], #2] &]],
		spellings[s]
	];
	op[s_String] := operatorItem[s, wsAll];
	postOp[s_String] := operatorItem[s, ws];
	(* a long name, in either spelling, then the trivia w *)
	longOp[name_String, w_] := ParseChoice @@ Map[
		Function[spelling, ParseAction[ParseLiteral[spelling] ~~ w, item[tokenLeaf[#1], #2] &]],
		longNameSpellings[name]
	];

	(* --- operands --- *)
	symbolItem = ParseAction[$concreteName ~~ ParseNotFollowedBy[ParseCharacter["_" | "`"]] ~~ ws, item[concreteLeaf[Symbol, #1], #3] &];
	blankItem = ParseAction[ParseOptional[$concreteName] ~~ ParseChoice[
			ParseAction[ParseLiteral["_."], {"_.", Missing[]} &],
			ParseAction[ParseChoice[ParseLiteral["___"], ParseLiteral["__"], ParseLiteral["_"]] ~~ ParseOptional[$concreteName], {#1, #2} &]
	] ~~ ws,
		Function[{name, blank, t}, item[blankNode[name, blank[[1]], blank[[2]]], t]]
	];
	numberItem = ParseAction[ParseLookahead[ParseCharacter[DigitCharacter | "."]] ~~ $numberText ~~ ws,
		If[numberTextValidQ[#2], item[concreteLeaf[concreteNumberKind[#2], #2], #3], errorTokenItem[Token`Error`Number, #2, #3]] &
	];
	stringItem = ParseAction[$string ~~ ws, item[concreteLeaf[String, #1], #2] &];
	slotItem = ParseAction[ParseChoice[
			ParseAction[ParseLiteral["##"] ~~ ParseOptional[$digits], slotNode],
			ParseAction[ParseLiteral["#"] ~~ ParseOptional[ParseChoice[$digits, $string, $concreteName]], slotNode]
	] ~~ ws,
		item[#1, #2] &
	];
	outItem = ParseAction[ParseChoice[
			ParseAction[syntaxToken["percents"], concreteLeaf[Token`PercentPercent, #] &],
			ParseAction[ParseLiteral["%"] ~~ ParseOptional[$digits], outNode]
	] ~~ ws,
		item[#1, #2] &
	];

	(* --- error tokens, each the whole of an expression it begins --- *)
	letterlikeItem = ParseAction[$letterlikeError ~~ ws, errorTokenItem[Token`Error`ExpectedLetterlike, #1, #2] &];
	unterminatedStringItem = ParseAction[ParseNotFollowedBy[$string] ~~ $unterminatedString ~~ ws, errorTokenItem[Token`Error`UnterminatedString, #2, #3] &];
	unterminatedCommentItem = ParseAction[$unterminatedComment ~~ ws, errorTokenItem[Token`Error`UnterminatedComment, #1, #2] &];
	unsupportedItem = ParseAction[syntaxToken["unsupported"] ~~ ws,
		errorTokenItem[Token`Error`UnsupportedToken, #1, #2] &
	];
	unhandledItem = ParseAction[$unhandledCharacter ~~ ws, errorTokenItem[Token`Error`UnhandledCharacter, #1, #2] &];
	strayItem = ParseAction[syntaxToken["stray_character"] ~~ ws, errorTokenItem[Token`Error`UnhandledCharacter, #1, #2] &];
	commentCloserItem = ParseAction[ParseLiteral["*)"] ~~ ws, errorTokenItem[Token`Error`UnexpectedCommentCloser, #1, #2] &];
	errorUnits = ParseChoice[letterlikeItem, unterminatedStringItem, unterminatedCommentItem, unsupportedItem, unhandledItem, strayItem, commentCloserItem];
	errorToken = ParseChoice[ParseCondition[numberItem, finalOperandQ], errorUnits];
	(* where no operand begins: an operand left out *)
	expectedOperand = ParseAction[ParseSucceed[Null], errorItem[Token`Error`ExpectedOperand] &];

	(* what can begin an operand, as CodeParser tells one: a token that is
		no error, an opener, a prefix operator *)
	leafAhead = ParseLookahead[ParseCharacter[_?leafStartQ]] ~~ ParseChoice[
		ParseCharacter["_" | "#" | "%" | "{"], ParseLiteral["<|"],
		ParseLiteral["("] ~~ ParseNotFollowedBy[ParseLiteral["*"]],
		syntaxToken["ascii_name_ahead"],
		ParseLookahead[ParseCharacter[_?nameStartQ]] ~~ $concreteName ~~ ParseNotFollowedBy[ParseLiteral["`"]],
		ParseLookahead[ParseCharacter[DigitCharacter | "."]] ~~ ParseCondition[$numberText, numberTextValidQ],
		ParseLookahead[ParseLiteral["\""]] ~~ $string,
		ParseLookahead[ParseCharacter[_?prefixOnlyStartQ]] ~~ ParseChoice @@ (ParseLiteral /@ Catenate[longNameSpellings /@ $prefixOnlyNames])
	];
	(* what begins an operand: a leaf, a [, a ;; and a prefix operator, a -, + or ! only as one, not
		as ->, != or += *)
	operandAhead = ParseLookahead[ParseChoice[leafAhead, ParseCharacter["["], RecRef[prefixAhead], ParseLiteral[";;"],
		ParseLookahead[ParseCharacter[_?longNameStartQ]] ~~ ParseChoice @@ (ParseLiteral /@ Catenate[longNameSpellings /@ $longNameTable["Prefix"][[All, 1]]])
	]];

	(* --- groups --- *)
	(* the closer of a group around, or one that closes none:
		Token`Error`UnexpectedCloser *)
	closerAhead = ParseLookahead[ParseCharacter[_?closerStartQ]] ~~ ParseChoice @@ (ParseLiteral /@ Keys[$closerLabels]);
	scopedCloser = ParseLookahead[ParseCharacter[_?closerStartQ]] ~~ ParseChoice @@ KeyValueMap[
		Function[{c, label}, ParseLiteral[c] ~~ ParseCondition[ParseScope[], MemberQ[#, label] &]], $closerLabels
	];
	strayCloser = ParseAction[ParseLookahead[ParseCharacter[_?closerStartQ]] ~~ ParseChoice @@ KeyValueMap[Function[{c, label},
		ParseAction[ParseLiteral[c] ~~ ParseCondition[ParseScope[], ! MemberQ[#, label] &] ~~ wsAll, errorTokenItem[Token`Error`UnexpectedCloser, #1, #3] &]
	],
		$closerLabels
	], #2 &
	];
	(* an expression, or expressions between commas, any of them left out:
		Token`Error`PrefixImplicitNull first, Token`Error`InfixImplicitNull
		after a comma; after a comma an expression is all but a closer, a
		comma and the end, an error token too *)
	commaOperator = ParseChoice[op[","], longOp["InvisibleComma", wsAll]];
	commaAhead = ParseChoice @@ (ParseLiteral /@ Prepend[longNameSpellings["InvisibleComma"], ","]);
	commaStep[e_] := ParseAction[commaOperator ~~ ParseOptional[ParseAction[ParseLookahead[ParseCharacter[_]] ~~ ParseNotFollowedBy[ParseChoice[closerAhead, commaAhead]] ~~ e, #3 &]],
		step[{}, kids[#1], If[MissingQ[#2], errorItem[Token`Error`InfixImplicitNull], #2]] &
	];
	commaExpression[e_, g_] := commaExpression[e, e, g];
	(* the first expression read by first, those after a comma by e *)
	commaExpression[first_, e_, g_] := ParseAction[
		ParseChoice[ParseAction[ParseLookahead[commaAhead], errorItem[Token`Error`PrefixImplicitNull] &], first] ~~
		ParseOptional[ParseAction[commaStep[e] ~~ ParseMany[ParseAction[g ~~ commaStep[e], ReplacePart[#2, 1 -> #1] &]], Prepend[#2, #1] &]],
		If[MissingQ[#2], #1, stepsItem[CodeParser`InfixNode, CodeParser`Comma, #1, #2]] &
	];
	(* what a group or the source holds between its ends: expressions,
		closers that close no group around, and an error token that begins
		an expression alone, no comma after it *)
	children[e_, g_] := ParseMany[ParseAction[ParseLookahead[ParseCharacter[_]] ~~ ParseNotFollowedBy[scopedCloser] ~~
		ParseChoice[strayCloser, ParseCondition[commaExpression[e, g], ! commaAfterErrorQ[#] &], errorToken] ~~ wsAll,
		Function[{at, notCloser, child, trivia}, item[child[[1]], Join[child[[2]], trivia]]]
	]];
	groupEnd[closes_List] := ParseChoice[
		ParseAction[ParseChoice @@ (ParseLiteral /@ closes) ~~ ws, {"Closed", #1, #2} &],
		ParseAction[ParseNotFollowedBy[ParseCharacter[_]], {"End"} &],
		ParseAction[ParseSucceed[Null], {"Closer"} &]
	];
	(* a group: an opener, what it holds with its closer's label in the
		scope, and its closer *)
	groupOf[opens_List, label_String, closes_List, tag_] := ParseAction[
		ParseChoice @@ Map[If[# === "(", ParseAction[ParseLiteral["("] ~~ ParseNotFollowedBy[ParseLiteral["*"]], "(" &], ParseLiteral[#]] &, opens] ~~ wsAll ~~
			ParseScoped[label, children[RecRef[nested], ParseSucceed[{}]]] ~~ groupEnd[closes],
		Function[{o, lead, cs, end}, groupItem[tag, o, lead, cs, end]]
	];
	group[open_String, close_String, tag_] := groupOf[{open}, close, {close}, tag];
	(* a call: the group after an operand, its head *)
	callOf[opens_List, label_String, closes_List, tag_] := ParseAction[
		ParseChoice @@ (ParseLiteral /@ opens) ~~ wsAll ~~ ParseScoped[label, children[RecRef[nested], ParseSucceed[{}]]] ~~ groupEnd[closes],
		Function[{o, lead, cs, end}, Function[h, With[{g = groupItem[tag, o, lead, cs, end]},
			item[CodeParser`CallNode[kids[h], First[g], <||>], Last[g]]
		]]]
	];
	longGroups = Map[groupOf[longNameSpellings[#[[1]]], #[[2]], longNameSpellings[#[[2]]], #[[3]]] &, $longNameTable["Groups"]];
	longCalls = Map[{"Call", {"Postfix", callOf[longNameSpellings[#[[1]]], #[[2]], longNameSpellings[#[[2]]], #[[3]]]}} &, $longNameTable["Calls"]];
	fileItem = ParseChoice[
		ParseAction[$unterminatedFile ~~ ws, errorTokenItem[Token`Error`UnterminatedFileString, #1, #2] &],
		ParseAction[$file ~~ ws, item[concreteLeaf[String, #1], #2] &],
		unterminatedStringItem,
		ParseAction[ParseSucceed[Null], errorItem[Token`Error`ExpectedFile] &]
	];
	getItem = ParseAction[op["<<"] ~~ fileItem, concreteNode[CodeParser`PrefixNode, Get, kids[#1], #2] &];

	(* --- postfix operators that read operands of their own --- *)
	call = callOf[{"["}, "]", {"]"}, CodeParser`GroupSquare];
	(* t::[a, ...], a type with parameters *)
	typeSpecifier = callOf[{"::["}, "]", {"]"}, CodeParser`GroupTypeSpecifier];
	(* a::b::c, each tag right after its ::, a name or a string *)
	tag = ParseChoice[
		ParseAction[ParseChoice[$string, $concreteName] ~~ ws, item[concreteLeaf[String, #1], #2] &],
		unterminatedStringItem,
		ParseAction[ParseSucceed[Null] ~~ ws, errorTokenItem[Token`Error`ExpectedTag, "", #2] &]
	];
	colons = ParseAction[ParseLiteral["::"] ~~ ParseNotFollowedBy[ParseLiteral["["]], tokenLeaf["::"] &];
	messageName = ParseAction[colons ~~ tag ~~ ParseMany[ParseAction[gap ~~ colons ~~ tag, step[#1, {#2}, #3] &]],
		Function[{c, first, rest}, Function[s, stepsItem[CodeParser`InfixNode, MessageName, s, Prepend[rest, step[{}, {c}, first]]]]]
	];
	(* a ~f~ b: its middle all that follows the first ~ up to a ~ after an operand of the middle's own,
		commas too, as CodeParser reads it; a ~ within an operand of an operator of the middle that
		binds less tightly than ~, or after a comma, begins a tilde of its own there, and with no
		second ~ the tilde is a SyntaxErrorNode of ExpectedTilde *)
	tilde = ParseAction[op["~"] ~~ ParseScoped["Tilde", RecRef[tildeMiddle]] ~~ ParseOptional[ParseAction[gap ~~ op["~"] ~~ RecRef[tildeOperand], step[#1, kids[#2], #3] &]],
		Function[{o1, m, second}, Function[l, If[MissingQ[second],
			concreteNode[CodeParser`SyntaxErrorNode, SyntaxError`ExpectedTilde, Join[kids[l], kids[o1]], m],
			stepsItem[CodeParser`TernaryNode, CodeParser`TernaryTilde, l, {step[{}, kids[o1], m], second}]
		]]]
	];
	(* a ;; b ;; c: the operand after the first ;; left out but for one a prefix operator begins,
		the ;; after b only with an operand after it, and a ;; after the span the beginning of a
		span of its own *)
	spanOperandItem = ParseAction[ParseNotFollowedBy[ParseLiteral[";;"]] ~~ operandAhead ~~ RecRef[spanOperand], #3 &];
	spanTail = ParseAction[postOp[";;"] ~~
			ParseChoice[ParseAction[ParseLookahead[RecRef[prefixAhead]] ~~ spanOperandItem, #2 &],
				ParseAction[ParseNotFollowedBy[RecRef[prefixAhead]] ~~ ParseOptional[spanOperandItem], #2 &]
			] ~~
			ParseOptional[ParseAction[postOp[";;"] ~~ spanOperandItem, step[{}, kids[#1], #2] &]] ~~
			ParseOptional[ParseAction[ParseLookahead[ParseLiteral[";;"]] ~~ RecRef[spanStartCell], #2 &]],
		Function[{semis, middle, third, next}, Function[a, spanItem[a, semis, middle, third, next]]]
	];
	(* a; b; c: an operand left out is Token`Fake`ImplicitNull *)
	semiStep = ParseAction[postOp[";"] ~~ ParseOptional[ParseAction[operandAhead ~~ RecRef[compoundOperand], #2 &]],
		step[{}, kids[#1], If[MissingQ[#2], implicitItem[Token`Fake`ImplicitNull], #2]] &
	];
	compound = ParseAction[semiStep ~~ ParseMany[ParseAction[gap ~~ semiStep, ReplacePart[#2, 1 -> #1] &]],
		Function[{first, rest}, Function[a, stepsItem[CodeParser`InfixNode, CompoundExpression, a, Prepend[rest, first]]]]
	];
	(* =. : the = then the ., trivia between, the . not a number's *)
	equalDot = ParseAction[op["="] ~~ ParseLiteral["."] ~~ ParseNotFollowedBy[ParseCharacter[DigitCharacter | "."]] ~~ ws,
		step[{}, kids[#1], item[tokenLeaf["."], #4]] &
	];
	unset = ParseAction[equalDot, Function[s, Function[a, stepsItem[CodeParser`BinaryNode, Unset, a, {s}]]]];
	tagSet = ParseAction[op["/:"] ~~ RecRef[tagLeft] ~~ ParseOptional[ParseAction[gap ~~ ParseChoice[
			ParseAction[op[":="] ~~ RecRef[tagRight], {TagSetDelayed, step[{}, kids[#1], #2]} &],
			ParseAction[equalDot, {TagUnset, #} &],
			ParseAction[op["="] ~~ RecRef[tagRight], {TagSet, step[{}, kids[#1], #2]} &]
	], {#1, #2} &
	]],
		Function[{slash, lhs, rest}, Function[t, If[MissingQ[rest],
			concreteNode[CodeParser`SyntaxErrorNode, SyntaxError`ExpectedSet, Join[kids[t], kids[slash]], lhs],
			stepsItem[CodeParser`TernaryNode, rest[[2, 1]], t, {step[{}, kids[slash], lhs], ReplacePart[rest[[2, 2]], 1 -> rest[[1]]]}]
		]]]
	];
	put[s_String, head_] := ParseAction[op[s] ~~ fileItem,
		Function[{o, file}, Function[x, stepsItem[CodeParser`BinaryNode, head, x, {step[{}, kids[o], file]}]]]
	];

	(* an integral: its integrand, then a \[DifferentialD] after it makes
		a PrefixBinaryNode, as \[Integral] f \[DifferentialD] x does *)
	differentialAhead = ParseChoice @@ (ParseLiteral /@ Catenate[longNameSpellings /@ {"DifferentialD", "CapitalDifferentialD"}]);
	integralItem = ParseChoice @@ Map[Function[r, ParseAction[
			longOp[r[[1]], wsAll] ~~ ParseScoped["Integrand", RecRef[integrandOperand]] ~~
				ParseOptional[ParseAction[ParseLookahead[differentialAhead] ~~ RecRef[integrandOperand], #2 &]],
			Function[{o, f, d}, If[MissingQ[d],
				concreteNode[CodeParser`PrefixNode, r[[2]], kids[o], f],
				concreteNode[CodeParser`PrefixBinaryNode, r[[3]], Join[kids[o], kids[f]], d]
			]]
	]],
		$longNameTable["Integrals"]
	];

	(* --- the operands of the table --- *)

	(* a : after an operand is the operand's, as CodeParser reads it: x:patt
		binds the name to its pattern, and a : after the pattern, or after a
		blank, makes an Optional; an operand left out binds a pattern as a
		name does, and a : after any other operand is an error (colonError).
		Within a pattern, where the scope's last but an integrand's is the
		pattern's, the operands take none: x:_:0 is an Optional of x:_ *)
	colonTaken = ParseCondition[ParseScope[], ! MatchQ[DeleteCases[#, "Integrand"], {___, "Pattern"}] &];
	patternOf[nameItem_] := ParseAction[nameItem ~~ ParseOptional[ParseAction[op[":"] ~~ colonTaken ~~ RecRef[patternRight] ~~
			ParseOptional[ParseAction[op[":"] ~~ RecRef[optionalRight], step[{}, kids[#1], #2] &]],
		{step[{}, kids[#1], #3], #4} &
	]],
		Function[{n, s}, Which[
			MissingQ[s], n,
			MissingQ[s[[2]]], stepsItem[CodeParser`BinaryNode, Pattern, n, {s[[1]]}],
			True, stepsItem[CodeParser`BinaryNode, Optional, stepsItem[CodeParser`BinaryNode, Pattern, n, {s[[1]]}], {s[[2]]}]
		]]
	];
	patternUnit = patternOf[symbolItem];
	(* a blank, and _:v its Optional; a : after _. is an error *)
	blankUnit = ParseAction[ParseCondition[blankItem, patternLikeQ] ~~
		ParseOptional[ParseAction[op[":"] ~~ colonTaken ~~ RecRef[optionalRight], step[{}, kids[#1], #3] &]],
		If[MissingQ[#2], #1, stepsItem[CodeParser`BinaryNode, Optional, #1, {#2}]] &
	];
	(* ;; b and ;; at the start: Token`Fake`ImplicitOne before it *)
	spanStart = ParseAction[spanTail, #[implicitItem[Token`Fake`ImplicitOne]] &];
	SetRec[spanStartCell, spanStart];
	otherUnits = ParseChoice[
		blankItem, numberItem, stringItem, slotItem, outItem,
		group["(", ")", CodeParser`GroupParen], group["{", "}", List], group["<|", "|>", Association],
		group["[", "]", CodeParser`GroupSquare], getItem, spanStart, Sequence @@ longGroups, integralItem
	];
	plainUnit = ParseChoice[symbolItem, otherUnits, errorUnits, expectedOperand];
	unit = ParseChoice[patternUnit, blankUnit, otherUnits, errorUnits, patternOf[expectedOperand]];

	(* --- operators whose parser gives the combining function --- *)
	binary[s_String, head_] := ParseAction[op[s], Function[o, Function[{l, r}, stepsItem[CodeParser`BinaryNode, head, l, {step[{}, kids[o], r]}]]]];
	prefix[s_String, head_] := ParseAction[op[s], Function[o, Function[x, concreteNode[CodeParser`PrefixNode, head, kids[o], x]]]];
	(* a postfix operator in its own spelling alone, as the held grammar reads it: a long name that
		shares the spelling is another operator's, \[Not] a Not and never a Factorial *)
	postfixSpellingItem[s_String] := ParseAction[longest[s, $concreteSpellings] ~~ ws, item[tokenLeaf[#1], #2] &];
	postfix[s_String, head_] := ParseAction[postfixSpellingItem[s], Function[o, Function[x, concreteNode[CodeParser`PostfixNode, head, kids[x], o]]]];
	longBinary[name_String, head_] := ParseAction[longOp[name, wsAll], Function[o, Function[{l, r}, stepsItem[CodeParser`BinaryNode, head, l, {step[{}, kids[o], r]}]]]];
	longPrefix[name_String, head_] := ParseAction[longOp[name, wsAll], Function[o, Function[x, concreteNode[CodeParser`PrefixNode, head, kids[o], x]]]];
	longPostfix[name_String, head_] := ParseAction[longOp[name, ws], Function[o, Function[x, concreteNode[CodeParser`PostfixNode, head, kids[x], o]]]];
	(* a : no operand takes: a SyntaxErrorNode of the operand before it alone and the
		operand after, read as a pattern is *)
	colonError = ParseAction[ParseAction[op[":"] ~~ colonTaken, #1 &] ~~ RecRef[patternRight], Function[{o, r}, Function[l,
		stepsItem[CodeParser`SyntaxErrorNode, SyntaxError`ExpectedSymbol, l, {step[{}, kids[o], r]}]
	]]];
	(* a chain of one head, its later operators past a newline *)
	chain[head_] := Function[{operands, operators}, stepsItem[CodeParser`InfixNode, head, First[operands],
		MapThread[Append, {operators, Rest[operands]}]
	]];
	flat[operator_, combine_] := {"InfixN", ParseAction[operator, step[{}, kids[#]] &], combine, ParseAction[gap ~~ operator, step[#1, kids[#2]] &]};
	dotOperator = ParseAction[ParseLiteral["."] ~~ ParseNotFollowedBy[ParseCharacter[DigitCharacter | "."]] ~~ wsAll, item[tokenLeaf["."], #3] &];
	(* a b: a product where an operand follows an operand on its line, an
		escape of linear syntax too, though no ; takes one *)
	productAhead = ParseChoice[leafAhead, syntaxToken["linear_escape"]];
	implicitTimes = ParseAction[ParseLookahead[productAhead], step[{}, {concreteLeaf[Token`Fake`ImplicitTimes, ""]}] &];
	(* in an integrand, a product does not begin at its \[DifferentialD] *)
	implicitTimesFirst = ParseAction[ParseLookahead[productAhead] ~~
			ParseNotFollowedBy[differentialAhead ~~ ParseCondition[ParseScope[], MatchQ[#, {___, "Integrand"}] &]],
		step[{}, {concreteLeaf[Token`Fake`ImplicitTimes, ""]}] &
	];
	inequality = chain[CodeParser`InfixInequality];
	plus = chain[Plus];
	times = chain[Times];

	(* the specs of the syntax's operators, {level, spec} each: none for a form
		the units read or for =., which unset reads; the head of a node
		CodeParser's tag, where the operator has one *)
	specs = Catenate[Map[Function[row, With[{s = row["Spelling"]}, Map[{row["Level"], #} &, Switch[row["Form"],
		"MessageName", {{"Postfix", messageName}},
		"Call", {{"Postfix", call}, {"Postfix", typeSpecifier}},
		"Derivative", {{"Postfix", postfix[s, concreteHead[row]]}},
		"Span", {{"Postfix", spanTail}},
		"TagSet", {{"Postfix", tagSet}},
		"Unset", {{"Postfix", unset}},
		"Put", {{"Postfix", put[s, concreteHead[row]]}},
		"Compound", {{"Postfix", compound}},
		"Pattern" | "Optional", {},
		"Ternary", {{"Postfix", tilde}},
		"Prefix", {{"Prefix", prefix[s, concreteHead[row]]}},
		"Postfix", If[row["Head"] === "Unset", {}, {{"Postfix", postfix[s, concreteHead[row]]}}],
		"InfixN", {Which[
			s === "", {"InfixN", implicitTimesFirst, chain[concreteHead[row]], implicitTimes},
			s === ".", flat[dotOperator, chain[concreteHead[row]]],
			True, flat[op[s], chain[concreteHead[row]]]
		]},
		"InfixL" | "InfixR", {{row["Form"], binary[s, concreteHead[row]]}}
	]]]], $syntaxOperators]];
	(* the long-name operators CodeParser reads, those of no ASCII operator
		above, at their precedences *)
	longSpecs = Join[
		Map[{#[[4]], If[#[[2]] === "InfixNode",
				flat[longOp[#[[1]], wsAll], chain[Replace[#[[3]], t_String :> Symbol["System`" <> t]]]],
				{If[#[[5]] === "Right", "InfixR", "InfixL"], longBinary[#[[1]], Replace[#[[3]], t_String :> Symbol["System`" <> t]]]}
		]} &,
			Select[$longNameTable["Infix"], ! KeyExistsQ[$asciiLongNames, #[[1]]] && #[[3]] =!= CodeParser`Comma &]
		],
		Map[{#[[4]], {"Prefix", longPrefix[#[[1]], Replace[#[[3]], t_String :> Symbol["System`" <> t]]]}} &,
			Select[$longNameTable["Prefix"], ! KeyExistsQ[$asciiLongNames, #[[1]]] && ! MemberQ[$longNameTable["Integrals"][[All, 1]], #[[1]]] &]
		],
		Map[{#[[4]], {"Postfix", longPostfix[#[[1]], Replace[#[[3]], t_String :> Symbol["System`" <> t]]]}} &, $longNameTable["Postfix"]],
		longCalls
	];
	specs = Join[specs, longSpecs];
	(* the : of colonError binds tighter than any operator *)
	specs = Append[specs, {Max[precedenceValue /@ specs[[All, 1]]] + 1, {"Postfix", colonError}}];

	table[u_, min_Integer] := ParseOperatorTable[u, levelsAbove[specs, min], "FinalOperand" -> finalOperandQ];
	(* the operators that bind more tightly than min, and the prefix ones of any precedence *)
	prefixedTable[u_, min_Integer] := ParseOperatorTable[u,
		levelsAbove[Select[specs, #[[2, 1]] === "Prefix" || precedenceValue[First[#]] > min &], -1], "FinalOperand" -> finalOperandQ
	];
	(* what begins an operand with an operator: a prefix operator, a << or an integral *)
	SetRec[prefixAhead, ParseChoice @@ Join[Cases[specs, {_, {"Prefix", p_}} :> p], {op["<<"]}, longOp[#, wsAll] & /@ $longNameTable["Integrals"][[All, 1]]]];
	SetRec[patternRight, ParseScoped["Pattern", table[plainUnit, $codeParserPrecedence["Fake`PatternColon"]]]];
	(* an Optional's value, where neither a pattern nor an integrand is the scope's last *)
	SetRec[optionalRight, ParseScoped["Optional", table[unit, $codeParserPrecedence["Fake`OptionalColon"]]]];
	(* a span's operand: what binds more tightly than ;;, and a prefix operator of any precedence,
		as in any other operand, its operand all that binds more tightly than it, as CodeParser reads
		it [W15 bug] *)
	With[{lows = Select[specs, #[[2, 1]] === "Prefix" && precedenceValue[First[#]] <= $codeParserPrecedence["SemiSemi"] &]},
		SetRec[spanOperand, table[ParseChoice[
				Sequence @@ Map[Function[s, ParseAction[s[[2, 2]] ~~ prefixedTable[unit, precedenceValue[First[s]]], #1[#2] &]], lows], unit
		],
			$codeParserPrecedence["SemiSemi"]
		]]
	];
	SetRec[compoundOperand, table[unit, $codeParserPrecedence["Semi"]]];
	SetRec[tagLeft, table[unit, $codeParserPrecedence["Equal"]]];
	SetRec[tagRight, table[unit, $codeParserPrecedence["Equal"] - 1]];
	SetRec[tildeOperand, table[unit, $codeParserPrecedence["Tilde"]]];
	(* an integrand binds as tightly as the integral's prefix operator *)
	SetRec[integrandOperand, table[unit, First[Cases[$longNameTable["Prefix"], {"Integral", _, _, p_Integer, _} :> p]]]];
	expression = table[unit, 0];
	SetRec[tildeMiddle, commaExpression[
		ParseOperatorTable[unit, levelsAbove[specs, 0], "FinalOperand" -> finalOperandQ, "Stop" -> gap ~~ op["~"]], expression, gap
	]];
	<|"Expression" -> expression, "Children" -> children[expression, gap]|>
]

(* ::Section:: *)
(*The source of each node*)

(* CodeParser's LineColumn convention: Source -> {{line, column} a node
	starts at, {line, column} just past it}. A leaf's is found from the text
	of the leaves before it, a token for what was left out taking no room;
	a node's runs from its first leaf to its last. The container lists
	where the tokens are that hold a line continuation, outside a string
	and inside one, and the strings and comments holding a newline or a
	tab. A leaf that holds a line continuation is marked continuedBy, the
	length of the one it begins with its value; a continuation at the end
	of the source, in no leaf, is listed where the source ends. *)
withSource[CodeParser`ContainerNode[kind_, children_List, meta_], continuedAtEnd_ : False] := Module[
	{at = {1, 1}, marks = <|"SimpleLineContinuations" -> {}, "ComplexLineContinuations" -> {}, "EmbeddedNewlines" -> {}, "EmbeddedTabs" -> {}|>,
	placed, leaf, placedChildren
	},
	leaf[head_, k_, s_String, m_] := With[{start = at},
		at = advanced[at, s];
		Scan[(marks[#] = Append[marks[#], start]) &, Union[tokenMarks[k, StringDrop[s, Lookup[m, continuedBy, 0]]],
			If[KeyExistsQ[m, continuedBy], {"SimpleLineContinuations"}, {}]
		]];
		head[k, s, Append[KeyDrop[m, continuedBy], CodeParser`Source -> {start, at}]]
	];
	placed[CodeParser`LeafNode[k_, s_String, m_]] := leaf[CodeParser`LeafNode, k, s, m];
	placed[CodeParser`ErrorNode[k_, s_String, m_]] := leaf[CodeParser`ErrorNode, k, s, m];
	placed[CodeParser`CallNode[head_List, group_, m_]] := With[{h = placed /@ head, g = placed[group]},
		CodeParser`CallNode[h, g, Append[m, CodeParser`Source -> {sourceOf[First[h]][[1]], sourceOf[g][[2]]}]]
	];
	placed[node_[tag_, kids_List, m_]] := With[{c = placed /@ kids},
		node[tag, c, Append[m, CodeParser`Source -> {sourceOf[First[c]][[1]], sourceOf[Last[c]][[2]]}]]
	];
	placedChildren = placed /@ children;
	If[continuedAtEnd, marks["SimpleLineContinuations"] = Append[marks["SimpleLineContinuations"], at]];
	CodeParser`ContainerNode[kind, placedChildren, Join[meta, Select[marks, # =!= {} &],
		If[placedChildren === {}, <||>, <|CodeParser`Source -> {{1, 1}, at}|>]
	]]
]

sourceOf[node_] := node[[-1, Key[CodeParser`Source]]]

(* the {line, column} just past the text s, begun at {line, column} *)
advanced[{line_, column_}, s_String] := With[{breaks = StringCount[s, "\r\n" | "\n" | "\r"]},
	If[ breaks === 0,
		{line, column + StringLength[s]},
		{line + breaks, 1 + StringLength[Last[StringSplit[s, "\r\n" | "\n" | "\r", All]]]}
	]
]

(* the container's lists a token's own text puts it in: a string's
	escaped newline is a complex line continuation, its newline not
	escaped and a comment's newline are embedded *)
tokenMarks[String | Token`Error`UnterminatedString, s_String] := With[{plain = StringDelete[s, "\\" ~~ _]},
	Join[
		If[StringContainsQ[s, "\\\n" | "\\\r"] && MemberQ[StringCases[s, "\\" ~~ c_ :> c], "\n" | "\r"], {"ComplexLineContinuations"}, {}],
		If[StringContainsQ[plain, "\n" | "\r"], {"EmbeddedNewlines"}, {}],
		If[StringContainsQ[s, "\t"], {"EmbeddedTabs"}, {}]
	]
]
tokenMarks[Token`Comment | Token`Error`UnterminatedComment, s_String] := Join[
	If[StringContainsQ[s, "\n" | "\r"], {"EmbeddedNewlines"}, {}],
	If[StringContainsQ[s, "\t"], {"EmbeddedTabs"}, {}]
]
tokenMarks[_, _String] := {}

(* ::Section:: *)
(*Line continuations and character escapes*)


(* A source with a \ in it, which may hold a line continuation or a character escape, is read by the
	reader's own reading of them, in WolframLanguageFast.wl: it takes the line continuations out, makes
	each character escape its character and keeps the positions in the source of the characters read. *)
readSource::usage = "readSource[s] gives {s read without its line continuations and with each character escape its character, the \
keptRuns of the positions in s of its characters}, {s, None} for a source of neither."
readSource[s_String] /; !StringContainsQ[s, "\\"] := {s, None}
readSource[s_String] := With[{spans = lineContinuations[s], escapes = characterEscapes[s]},
	If[ spans === {} && escapes === {}, {s, None},
		With[{edits = SortBy[Join[Thread[{spans, ""}], escapes], #[[1, 1]] &]},
			{StringReplacePart[s, edits[[All, 2]], edits[[All, 1]]], keptOf[StringLength[s], Join[spans, Map[{#[[1]] + 1, #[[2]]} &, escapes[[All, 1]]]]]}
		]
	]
]

(* The concrete tree of a source without line continuations is built from the reader's tokens and
	program by WolframLanguageConcreteTree.wl, which loads at the first concrete tree asked for, where
	fastConcrete has no definitions yet: a program that only reads loads none of it. A concrete tree
	the readers make in the middle of a read, of linear syntax for one, never loads it, since a file
	cannot be read while a read goes on: it is built by the grammar where the file is not read yet.
	The boxes of code, which are asked for outside a read, load it. $concreteByGrammar True has the grammar read every source, as the checks of the builder against
	the grammar do. *)

lineContinuations::usage = "lineContinuations[s] gives the spans of the line continuations of s, {} for none."
lineContinuations[s_String] := If[StringContainsQ[s, "\\\n" | "\\\r"], continuationSpans[s], {}]

(* ::Section:: *)
(*What CodeParser reads again*)

(* Of a group the source leaves open at its end, and of a string or a
	comment it does not close, CodeParser keeps what lies on the lines of
	the first chunk of its own: up to the last line, but blank ones, before
	a line that begins an annotation comment, a directive or a definition.
	The group keeps the leaves in that span, its children's too; the token
	the text there. The rest of the source is in neither (Error.wl of the
	CodeParser paclet, MIT). *)
$chunkPattern = RegularExpression["(?m)(" <> "^\\(\\* *:.*$" <> ")|(" <>
	"^(BeginPackage|Begin|Needs|End|EndPackage|Clear|ClearAll|SetOptions|SetAttributes|System`Private`NewContextPath|System`Private`RestoreContextPath|Protect|Unprotect|Package|PackageImport|PackageScope|PackageExport|Get|SetDelayed|UpSetDelayed|TagSetDelayed)\\[.*$" <>
	")|(" <> "^[a-zA-Z$].*(:?\\=).*$" <> ")"
]

reparsed[tree_, s_String] := If[
	FreeQ[tree, Token`Error`UnterminatedString | Token`Error`UnterminatedComment] &&
		! MemberQ[tree, CodeParser`GroupMissingCloserNode[_, _, m_ /; TrueQ[m[unterminated]]], Infinity],
	tree,
	readAgain[tree, StringSplit[s, "\r\n" | "\n" | "\r", All]]
]

readAgain[CodeParser`ErrorNode[tok : Token`Error`UnterminatedString | Token`Error`UnterminatedComment, _, meta_], lines_] :=
	With[{b = chunkEnd[meta[CodeParser`Source], lines]},
		CodeParser`ErrorNode[tok, StringRiffle[Prepend[Rest[b[[2]]], StringDrop[First[b[[2]]], b[[1, 1, 2]] - 1]], "\n"],
			<|CodeParser`Source -> First[b]|>
		]
	]
readAgain[n : (CodeParser`LeafNode | CodeParser`ErrorNode)[_, _String, _], _] := n
readAgain[CodeParser`CallNode[head_List, group_, meta_], lines_] :=
	CodeParser`CallNode[readAgain[#, lines] & /@ head, readAgain[group, lines], meta]
readAgain[node_[tag_, children_List, meta_], lines_] := With[{c = readAgain[#, lines] & /@ children},
	If[ TrueQ[meta[unterminated]],
		With[{b = First[chunkEnd[meta[CodeParser`Source], lines]]},
			node[tag, Cases[c, (CodeParser`LeafNode | CodeParser`ErrorNode)[_, _, m_ /; sourceWithinQ[b, m[CodeParser`Source]]], Infinity],
				<|CodeParser`Source -> b|>
			]
		],
		node[tag, c, meta]
	]
]
readAgain[CodeParser`ContainerNode[kind_, children_List, meta_], lines_] := CodeParser`ContainerNode[kind, readAgain[#, lines] & /@ children, meta]

(* {the span from where the source begins to the end of its chunk's last
	line, but blank ones, the lines of the chunk up to that one} *)
chunkEnd::usage = "chunkEnd[{start, end}, lines] gives {the span from start to the end of the last line of its chunk that is not blank, \
the lines of the chunk up to that one}."
chunkEnd[{start_, end_}, lines_List] := With[{chunk = First[Split[Take[lines, {First[start], First[end]}], !StringMatchQ[#2, $chunkPattern] &]]},
	{last = Length[chunk] - LengthWhile[Reverse[chunk], # === "" &]},
	{{start, {First[start] + last - 1, StringLength[chunk[[last]]] + 1}}, Take[chunk, last]}
]

(* a span within a span, by CodeParser's line and column test *)
sourceWithinQ[span_, {a_, b_}] := positionWithinQ[span, a] && positionWithinQ[span, b]
positionWithinQ[{{l1_, c1_}, {l2_, c2_}}, {l_, c_}] := Which[
	! (l1 <= l <= l2),
		False,
	l == l1 == l2,
		c1 <= c <= c2,
	l == l1,
		c1 <= c,
	l == l2,
		c <= c2,
	True,
		True
]

(* <|"Program" -> the parser of a whole source, the children of its
	ContainerNode, "Statement" -> that of the source's children|> *)
concreteGrammar[] := Module[{comment, spaces, newline, lineTrivia, allTrivia, nested, top, statement},
	comment = ParseAction[syntaxToken["concrete_comment"], {concreteLeaf[Token`Comment, #]} &];
	spaces = ParseChoice[
		ParseAction[syntaxToken["concrete_blanks"], Function[s, concreteLeaf[Whitespace, #] & /@ Characters[s]]],
		ParseAction[ParseChoice @@ (ParseLiteral /@ $longWhitespace), {concreteLeaf[Whitespace, #]} &]
	];
	newline = ParseChoice[
		ParseAction[syntaxToken["concrete_newline"], {concreteLeaf[Token`Newline, #]} &],
		ParseAction[ParseChoice @@ (ParseLiteral /@ $longNewlines), {concreteLeaf[Token`Newline, #]} &]
	];
	(* each looked for only at a character that can begin it *)
	lineTrivia = ParseAction[ParseMany[ParseAction[ParseLookahead[ParseCharacter[_?lineTriviaStartQ]] ~~ ParseChoice[spaces, comment], #2 &]],
		Function[Catenate[{##}]]
	];
	allTrivia = ParseAction[ParseMany[ParseAction[ParseLookahead[ParseCharacter[_?allTriviaStartQ]] ~~ ParseChoice[spaces, newline, comment], #2 &]],
		Function[Catenate[{##}]]
	];
	nested = RecCell[];
	SetRec[nested, concreteParser[allTrivia, allTrivia, nested]["Expression"]];
	top = concreteParser[lineTrivia, allTrivia, nested]["Children"];
	statement = ParseAction[top, Function[Catenate[kids /@ {##}]]];
	<|"Program" -> ParseAction[allTrivia ~~ top, Function[{lead, items}, Join[lead, Catenate[kids /@ items]]]],
		"Statement" -> statement
	|>
]

(* ::Section:: *)
(*The parsers, each built once*)

(* Each parser is built at its first use: building the grammar takes longer than loading the
	paclet. *)
$astGrammar := $astGrammar = grammar[ASTAlgebra]
$heldGrammar := $heldGrammar = grammar[WolframLanguageSemantic]

(* Each reads a source with line continuations without them and with its
	character escapes their characters: the held expressions need nothing
	more, the nodes are given their places in the source, and so is a
	failure. *)
WolframLanguageAST[s_String] := With[{read = readSource[s]},
	If[ read[[2]] === None,
		With[{r = parsed[$astGrammar, s]}, If[FailureQ[r], r, ASTAddSource[ASTContainer[r], s]]],
		With[{r = parsed[$astGrammar, read[[1]]], kept = read[[2]]},
			If[FailureQ[r], continuedFailure[r, kept, s], ASTAddSource[continuedOffsets[ASTContainer[r], kept], s]]
		]
	]
]

(* The held expressions, read by the reader of WolframLanguageFast.wl, which
	reads the source in one pass over its tokens and fails where the
	kernel's reader stops. With $fastHeldReader False the grammar reads it,
	as the checks of the reader against the grammar do. *)
$fastHeldReader = True

WolframLanguageHeld[s_String] := With[{read = readSource[s]},
	With[{clean = read[[1]], kept = read[[2]]},
		With[{fast = If[TrueQ[$fastHeldReader], fastHeld[clean], None]},
			Which[
				ListQ[fast], DeleteCases[fast, HoldComplete[Null]],
				FailureQ[fast], If[kept === None, fast, continuedFailure[fast, kept, s]],
				True, With[{r = grammarFailure[parsed[$heldGrammar, clean], StringLength[clean]]},
					Which[! FailureQ[r], DeleteCases[expressions[r], HoldComplete[Null]], kept === None, r, True, continuedFailure[r, kept, s]]
				]
			]
		]
	]
]

(* a failure of the grammar, which reads only the source the fast reader does not take: the
	source ending too early where it stops past its end *)
grammarFailure[f_Failure, length_Integer] := Failure[f[[1]], Append[f[[2]], "Incomplete" -> TrueQ[f["Position"] > length]]]
grammarFailure[other_, _] := other

$concreteGrammar := $concreteGrammar = concreteGrammar[]

(* The tree of a source the reader reads whole is built from its tokens and program by fastConcrete
	(WolframLanguageConcreteTree.wl), in one pass; the grammar reads any other source, and every source where
	$concreteByGrammar is True, as the checks of the builder against the grammar do. *)
WolframLanguageConcrete[s_String] := With[{spans = lineContinuations[s]},
	If[ spans === {},
		With[{r = If[ !TrueQ[$concreteByGrammar] && (DownValues[fastConcrete] =!= {} || $concreteTreeLoads =!= False),
				If[ DownValues[fastConcrete] === {},
					Block[{$ContextPath = {"Wolfram`Parser`Languages`WolframLanguage`", "Wolfram`Parser`", "System`"}, $Context = "Global`"},
						Get[FileNameJoin[{$languagesDirectory, "WolframLanguageConcreteTree.wl"}]]
					]
				];
				Replace[fastConcrete[s], None :> parsed[$concreteGrammar, s]],
				parsed[$concreteGrammar, s]]},
			If[FailureQ[r], r, reparsed[withSource[CodeParser`ContainerNode[String, r, <||>]], s]]
		],
		With[{r = parsed[$concreteGrammar, StringReplacePart[s, "", spans]], kept = keptOf[StringLength[s], spans]},
			If[ FailureQ[r],
				continuedFailure[r, kept, s],
				reparsed[withSource[CodeParser`ContainerNode[String, continuedLeaves[r, s, kept], <||>], spans[[-1, 2]] === StringLength[s]], s]
			]
		]
	]
]

(* a file's text read as UTF-8, its container a File one naming it *)
WolframLanguageConcrete[File[f_String]] := With[{bytes = ReadByteArray[f]},
	With[{r = WolframLanguageConcrete[If[ByteArrayQ[bytes], ByteArrayToString[bytes, "UTF-8"], ""]]},
		If[FailureQ[r], r, CodeParser`ContainerNode[File, r[[2]], Append[r[[3]], "FileName" -> ExpandFileName[f]]]]
	]
]

(* ::Section:: *)
(*The front end's boxes*)

(* The boxes Wolfram 15's front end makes of typed text, which it gives a kernel that sends it
	FrontEnd`ReparseBoxStructurePacket: the concrete syntax tree's tokens as strings, each node a
	RowBox of its children. Whitespace, newlines and comments at the edges of a node stand outside
	it, in the row around it, and a comment is a row of its own, its text read as code. *)
WolframLanguageBoxes[s_String] := If[ StringFreeQ[s, $activeLinearOpen],
	frontEndBoxesOf[s],
	(* active linear syntax, \(...\) in its private-use characters, is one piece of text to the
		front end, quotes and all: each span stands for a name while the rest is read *)
	With[{spans = activeLinearSpans[s]},
		With[{keys = Table["zzActiveLinear" <> IntegerString[i] <> "zz", {i, Length[spans]}]},
			Replace[
				frontEndBoxesOf[StringReplacePart[s, keys, spans]],
				text_String :> RuleCondition[StringReplace[text, Thread[keys -> (StringTake[s, #] & /@ spans)]]],
				{0, Infinity}
			]
		]
	]
]

(* A list of tokens, strings and boxes, read as the front end reads the tokens of a row it
	regroups: each box an operand, each string a token of its own. A box stands for a name and
	tokens are kept apart by an invisible blank while the text is read. *)
WolframLanguageBoxes[items_List] := With[
	{keys = Table["zzBoxOperand" <> IntegerString[i] <> "zz", {i, Length[items]}], separator = FromCharacterCode[8288]},
	With[
		{
			text = StringRiffle[MapThread[If[StringQ[#1], #1, #2] &, {items, keys}], separator],
			(* each name looked up, not tried against a rule of every box at every part *)
			boxOf = Association[MapThread[If[StringQ[#1], Nothing, #2 -> #1] &, {items, keys}]]
		},
		Replace[
			DeleteCases[WolframLanguageBoxes[text], separator, Infinity],
			{key_String /; KeyExistsQ[boxOf, key] :> boxOf[key], RowBox[{one_}] :> one},
			{0, Infinity}
		]
	]
]

frontEndBoxesOf::usage = "frontEndBoxesOf[s] gives the front end's boxes of the source s."
frontEndBoxesOf[s_String] := With[{items = frontEndSourceItems[s]}, If[FailureQ[items], items, frontEndRow[items]]]

$activeLinearOpen = FromCharacterCode[63433];
$activeLinearClose = FromCharacterCode[63424];

activeLinearSpans::usage = "activeLinearSpans[s] gives the {start, end} of each outermost span of active linear syntax in s, from its \\( to the \\) that closes it."
activeLinearSpans[s_String] := Module[{depth = 0, start = 0, spans = {}},
	Do[
		Switch[StringTake[s, {i}],
			$activeLinearOpen, If[depth === 0, start = i]; depth++,
			$activeLinearClose, If[depth > 0, depth--; If[depth === 0, AppendTo[spans, {start, i}]]]
		],
		{i, StringLength[s]}
	];
	spans
]

frontEndSourceItems::usage = "frontEndSourceItems[s, top] gives the front end's boxes of the top-level items of the source s, in order, or the failure of its concrete syntax tree; top is False for the text of a comment."
(* the tree by the builder, loaded here if it is not yet: boxes are asked for outside a read, and a
	kernel makes the builder from its compiled unit *)
frontEndSourceItems[s_String, top_ : True] := With[{tree = WolframLanguageConcrete[s]},
	Which[
		FailureQ[tree], tree,
		(* a string that stands alone the front end keeps as it is typed, its long names spelled out *)
		MatchQ[tree[[2]], {CodeParser`LeafNode[String, _, _]}], {s},
		True, Join @@ (frontEndItems /@ If[top, frontEndTrailingBlank[tree[[2]]], tree[[2]]])
	]
]

(* a blank at the end of the source after an operand is in the row of the innermost operator
	before it; after a bracket, a call or an operator it stands outside, in the row around *)
frontEndTrailingBlank::usage = "frontEndTrailingBlank[children] gives the top-level children of a source, the blanks closing it given to the operator before them."
frontEndTrailingBlank[{before___, node_, blank : CodeParser`LeafNode[Whitespace, _, _] ..}] /; ! MissingQ[frontEndBlankHolder[node, {blank}]] :=
	{before, frontEndBlankHolder[node, {blank}]}
frontEndTrailingBlank[children_List] := children

frontEndOperatorNodeQ::usage = "frontEndOperatorNodeQ[node] is True for a node of an operator and its operands."
frontEndOperatorNodeQ[(CodeParser`InfixNode | CodeParser`BinaryNode | CodeParser`PrefixNode | CodeParser`TernaryNode | CodeParser`PrefixBinaryNode)[_, _List, _]] := True
frontEndOperatorNodeQ[_] := False

frontEndOperandQ::usage = "frontEndOperandQ[node] is True for what ends an expression as an operand: a name, a number, a string, a token such as x_, a group or a call."
frontEndOperandQ[CodeParser`LeafNode[kind_, _, _]] := ! StringStartsQ[ToString[kind], "Token`"]
frontEndOperandQ[node_] := ! frontEndOperatorNodeQ[node] && MatchQ[node, (CodeParser`CompoundNode | CodeParser`BlankNode | CodeParser`BlankSequenceNode | CodeParser`BlankNullSequenceNode |
	CodeParser`PatternBlankNode | CodeParser`PatternBlankSequenceNode | CodeParser`PatternBlankNullSequenceNode | CodeParser`OptionalDefaultPatternNode |
	CodeParser`GroupNode | CodeParser`CallNode)[___]]

frontEndBlankHolder::usage = "frontEndBlankHolder[node, blanks] gives node with blanks held by its innermost operator whose last operand ends it, or Missing where none does."
frontEndBlankHolder[node_?frontEndOperatorNodeQ, blanks_List] := With[{last = Last[node[[2]]]},
	Which[
		frontEndOperatorNodeQ[last] && ! MissingQ[frontEndBlankHolder[last, blanks]], ReplacePart[node, {2, -1} -> frontEndBlankHolder[last, blanks]],
		frontEndOperandQ[last], frontEndKeepBlank[node, blanks],
		True, Missing["NoOperand"]
	]
]
frontEndBlankHolder[_, _] := Missing["NoOperator"]

frontEndKeepBlank::usage = "frontEndKeepBlank[node, blanks] stands for node with the blanks closing the source in its row."

frontEndTrivia::usage = "frontEndTrivia[box] marks the box of whitespace, a newline or a comment in the items of a node, which go outside the node where they stand at its edge."

frontEndRow::usage = "frontEndRow[items] gives a row of boxes as the front end holds it: no empty strings, a run of spaces and tabs one string, one item alone, more in a RowBox, none \"\"."
(* the runs of blanks are split off in one pass, in time linear in the row: Split puts two
	items together only when both are blanks, so each run of two or more is a run of blanks *)
frontEndRow[items_List] := Replace[
	Join @@ Replace[
		Split[DeleteCases[items /. frontEndTrivia[box_] :> box, ""],
			StringQ[#1] && StringQ[#2] && StringMatchQ[#1, (" " | "\t") ..] && StringMatchQ[#2, (" " | "\t") ..] &],
		run : {_, __} :> {StringJoin[run]},
		{1}
	],
	{{} -> "", {one_} :> one, row_ :> RowBox[row]}
]

frontEndNode::usage = "frontEndNode[items] gives the items a node stands for in the row around it: its row, with the trivia at its edges before and after it."
frontEndNode[items_List] := With[{core = DeleteCases[items, ""]},
	With[{before = LengthWhile[core, MatchQ[_frontEndTrivia]], after = LengthWhile[Reverse[core], MatchQ[_frontEndTrivia]]},
		If[ before === Length[core],
			core,
			Join[Take[core, before], {frontEndRow[core[[before + 1 ;; Length[core] - after]]]}, Take[core, -after]]
		]
	]
]

frontEndText::usage = "frontEndText[t] gives the text of a token as the front end holds it, its long names their characters, in a string too; a \\\\ stays two characters."
frontEndText[t_String] := If[StringFreeQ[t, "\\["], t,
	StringReplace[t, {
		"\\\\" -> "\\\\",
		"\\[" ~~ name : (LetterCharacter | DigitCharacter) .. ~~ "]" /; KeyExistsQ[longNameCharacters[], name] :> longNameCharacters[][name]
	}]
]

frontEndComment::usage = "frontEndComment[t] gives the front end's boxes of the comment t, closed or not: a row of its opener, its text read as code and its closer."
frontEndComment[t_String] := With[{closed = StringEndsQ[t, "*)"] && StringLength[t] >= 4},
	With[{body = StringTake[t, {3, If[closed, -3, -1]}]},
		frontEndRow[Join[{"(*"}, frontEndCommentItems[body], If[closed, {"*)"}, {}]]]
	]
]

(* the front end reads a comment's text as inside brackets, where a newline ends no expression *)
frontEndCommentItems::usage = "frontEndCommentItems[body] gives the front end's boxes of the text of a comment, as items."
frontEndCommentItems[body_String] := Replace[
	If[ StringContainsQ[body, "\n"],
		Replace[WolframLanguageConcrete["(" <> body <> ")"], {
			CodeParser`ContainerNode[_, {CodeParser`GroupNode[CodeParser`GroupParen, {_, inner___, _}, _]}, _] :> Join @@ (frontEndItems /@ {inner}),
			_ :> frontEndSourceItems[body, False]
		}],
		frontEndSourceItems[body, False]
	],
	_?FailureQ :> {body}
]

frontEndOpen::usage = "frontEndOpen[items] gives the items of a group not closed, its opener and what follows it in one row."
frontEndOpen[{opener_, rest___}] := Replace[frontEndNode[{rest}], {{} :> {opener}, after_ :> {opener, frontEndRow[after]}}]

frontEndToken::usage = "frontEndToken[children] gives the items of what the front end reads as one token, a pattern's or a slot's parts: one string where every part is one."
frontEndToken[children_List] := With[{parts = frontEndRow[frontEndItems[#]] & /@ children},
	If[AllTrue[parts, StringQ], {StringJoin[parts]}, frontEndNode[parts]]
]

(* =. is one token to the front end *)
frontEndUnset::usage = "frontEndUnset[children] gives the children of an Unset or TagUnset node, its = and . one token."
frontEndUnset[children_List] := SequenceReplace[children,
	{CodeParser`LeafNode[Token`Equal, "=", data_], CodeParser`LeafNode[Token`Dot, ".", _]} :> CodeParser`LeafNode[Token`EqualDot, "=.", data]]

frontEndItems::usage = "frontEndItems[node] gives the front end's boxes of a node of a concrete syntax tree, as the items it stands for in the row around it."
frontEndItems[CodeParser`LeafNode[Whitespace | Token`Newline, t_String, _]] := {frontEndTrivia[t]}
frontEndItems[CodeParser`LeafNode[Token`Comment, t_String, _]] := {frontEndTrivia[frontEndComment[t]]}
frontEndItems[CodeParser`ErrorNode[Token`Error`UnterminatedComment, t_String, _]] := {frontEndTrivia[frontEndComment[t]]}
frontEndItems[CodeParser`LeafNode[_, t_String, _]] := {frontEndText[t]}
frontEndItems[(CodeParser`ErrorNode | CodeParser`SyntaxErrorNode)[_, t_String, _]] := {frontEndText[t]}
frontEndItems[(CodeParser`CompoundNode | CodeParser`BlankNode | CodeParser`BlankSequenceNode | CodeParser`BlankNullSequenceNode |
	CodeParser`PatternBlankNode | CodeParser`PatternBlankSequenceNode | CodeParser`PatternBlankNullSequenceNode |
	CodeParser`OptionalDefaultPatternNode | CodeParser`OptionalDefaultNode)[_, children_List, _]] := frontEndToken[children]
(* y'' is one token of primes to the front end *)
frontEndItems[CodeParser`PostfixNode[Derivative, {inner_, CodeParser`LeafNode[_, primes_String, _]}, _]] := {Replace[frontEndRow[frontEndItems[inner]], {
	RowBox[{base_, before_String /; StringMatchQ[before, "'" ..]}] /; MatchQ[inner, CodeParser`PostfixNode[Derivative, _, _]] :> RowBox[{base, before <> primes}],
	boxes_ :> RowBox[{boxes, primes}]
}]}
(* !! before an operand is two !s to the front end *)
frontEndItems[CodeParser`PrefixNode[CodeParser`PrefixNot2, {_, rest___}, _]] := frontEndNode[Join[{"!"}, frontEndNode[Join[{"!"}, Join @@ (frontEndItems /@ {rest})]]]]
frontEndItems[frontEndKeepBlank[node_, blanks_List]] := Replace[frontEndItems[node], {
	{before___, RowBox[row_List]} :> {before, frontEndRow[Join[row, Join @@ (frontEndItems /@ blanks)]]},
	{before___, last_} :> {before, frontEndRow[Join[{last}, Join @@ (frontEndItems /@ blanks)]]}
}]
frontEndItems[(head : CodeParser`BinaryNode | CodeParser`TernaryNode)[op : Unset | CodeParser`TagUnset,
	children : {___, CodeParser`LeafNode[Token`Equal, _, _], CodeParser`LeafNode[Token`Dot, _, _], ___}, data_]] :=
	frontEndItems[head[op, frontEndUnset[children], data]]
frontEndItems[CodeParser`CallNode[head_List, CodeParser`GroupMissingCloserNode[_, children_List, _], _]] :=
	frontEndNode[Join[Join @@ (frontEndItems /@ head), frontEndOpen[Join @@ (frontEndItems /@ children)]]]
frontEndItems[CodeParser`CallNode[head_List, _[_, children_List, _], _]] := frontEndNode[Join @@ (frontEndItems /@ Join[head, children])]
frontEndItems[CodeParser`GroupMissingCloserNode[_, children_List, _]] := frontEndNode[frontEndOpen[Join @@ (frontEndItems /@ children)]]
frontEndItems[_[_, children_List, _]] := frontEndNode[Join @@ (frontEndItems /@ children)]

(* A source stops being read at the first statement that cannot be; that
	statement read alone says where and why, which the source's own failure
	(the end of input expected at the statement's start) does not. *)
parsed[g_Association, s_String] := With[{r = Parse[g["Program"], s]},
	If[FailureQ[r] && r["Expected"] === "<end of input>", statementFailure[g, s, r["Position"]], r]
]

statementFailure[g_Association, s_String, start_Integer] := With[{r = ParsePartial[g["Statement"], StringDrop[s, start - 1]]},
	If[FailureQ[r],
		parseFailure[r["Position"] + start - 1, expectedLabel[r["Expected"]], r["Found"]],
		(* the statement is read, then something that cannot follow it *)
		With[{at = StringLength[s] - StringLength[Last[r]] + 1},
			parseFailure[at, "<operator, newline or end of input>", StringTake[s, {at}]]
		]
	]
]

(* where an operand was expected, the alternatives that could begin one are
	named as that *)
expectedLabel[e_List] /; MemberQ[e, "regex /[A-Za-z$`][A-Za-z0-9$`]*/"] := "<expression>"
expectedLabel[e_] := e

parseFailure[pos_Integer, expected_, found_] := Failure["ParseError", <|
	"MessageTemplate" -> "Parse failed at position `Position`: expected `Expected`, found `Found`.",
	"MessageParameters" -> <|"Position" -> pos, "Expected" -> expected, "Found" -> found|>,
	"Position" -> pos, "Expected" -> expected, "Found" -> found
|>
]

End[]

EndPackage[]
