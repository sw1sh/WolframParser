(* :Title: Parser *)
(* :Context: Wolfram`Parser` *)
(* :Summary:
	A general, fast, composable parser library for the Wolfram Language.

	v0.2 prototype: the interpretive path against the doc-driven-dev
	spec in docs/Symbols/. Every Parse* constructor wraps into a single
	ParserCombinator[type, args, opts] head; the wrapper carries
	UpValues for the WL operators that overload to combinator
	composition (Alternatives, StringExpression, Repeated, RepeatedNull,
	Optional) and a SubValues rule that makes pc[input] equivalent to
	Parse[pc, input]. The compile path (ParserCompile / FunctionCompile
	lowering) is stubbed; presence of a "Code" entry in the options
	is the canonical "is this compiled?" marker.

	type is a String ("Literal", "Character", "Sequence", "Choice",
	"Many", "Some", "Optional", "Between", "Lookahead",
	"NotFollowedBy", "Try", "Action", "Capture", "Recursive",
	"OperatorTable", "Succeed", "Fail"), kept open so future combinator additions do
	not need to mint a fresh System symbol.

	Design references:
		docs/Tutorials/ParserLandscape.md
		docs/Tutorials/DesignAndCompilationStrategy.md
		docs/Guides/WolframParser.md
		docs/Symbols/*.md
*)

BeginPackage["Wolfram`Parser`"]

Parse::usage = "Parse[parser, input] runs parser against input. Returns the parse result on success or a Failure[\"ParseError\", ...] on failure (usable with Confirm / Enclose). Requires the parser to consume the entire input; use ParsePartial to accept a leftover. The option \"Memoize\" -> True enables packrat memoisation: each nonterminal's result is cached per {rule, position}, making an ordered-choice grammar that re-parses a shared operand run in linear time instead of backtracking exponentially. It is sound for PEG, so it never changes the result - only trades O(input x rules) space for the speed; off by default."

ParsePartial::usage = "ParsePartial[parser, input] runs parser against input and returns {result, leftover} on success, or a Failure[\"ParseError\", ...] on failure."

ParserCompile::usage = "ParserCompile[parser] returns a ParserCombinator with a \"Code\" entry in its options that, when called, runs the parser. The default backend lowers the combinator tree to a single FunctionCompile'd function (fast for small/medium grammars; recursive grammars need \"Recursive\" -> True and stay interpretive otherwise). ParserCompile[parser, Method -> \"PEGVM\"] uses an LPEG-style parsing machine instead: the grammar is lowered to an integer instruction table run on a once-compiled native VM, which scales to large recursive grammars (LaTeX, TPTP) that FunctionCompile cannot. The returned object can be Export'd and re-Import'd without recompiling."

ParserCombinator::usage = "ParserCombinator[type, args, opts] is the single computable wrapper every parser is represented as. Build one by calling a Parse* constructor, never by hand. Carries operator UpValues (Alternatives | StringExpression | Repeated | RepeatedNull | Optional) and a SubValues rule that makes pc[input] equivalent to Parse[pc, input]."

ParserCombinatorQ::usage = "ParserCombinatorQ[expr] tests whether expr is a normalised ParserCombinator."

ParseLiteral::usage = "ParseLiteral[s] returns the ParserCombinator that matches the exact string s."

ParseCharacter::usage = "ParseCharacter[pat] returns the ParserCombinator that matches a single character against the character-class pattern pat."

ParseRegex::usage = "ParseRegex[regex] returns the ParserCombinator that matches as much input as the regex consumes from the current position, returning the matched string.  regex is a string (PCRE-style, the same shape `RegularExpression` takes). The match is sought in a window of the input from the current position, 4096 characters that double while the match reaches the window's end, so reading a long input stays linear; a regex that looks past its match, by a lookahead (?= (?! or an end anchor $ \\z \\Z, is matched against the whole rest."

ParseSucceed::usage = "ParseSucceed[val] returns the ParserCombinator that always succeeds with val, consuming nothing."

ParseFail::usage = "ParseFail[msg] returns the ParserCombinator that always fails with msg."

ParsePosition::usage = "ParsePosition[] returns the ParserCombinator that yields the current 1-based character position and consumes nothing. Bracket a sub-parser (ParsePosition[] ~~ p ~~ ParsePosition[]) to capture the source span p covers - the start position, then p's value, then the end position (one past the last character consumed)."

ParseSequence::usage = "ParseSequence[p1, p2, ...] matches each pi in order; result is the list of their results."

ParseChoice::usage = "ParseChoice[p1, p2, ...] tries each pi in order (PEG-ordered) and returns the first match."

ParseChoiceLongest::usage = "ParseChoiceLongest[p1, p2, ...] runs every pi at the current position and returns the longest successful match (POSIX-style). Slower than ParseChoice (it cannot stop at the first hit) but correct for grammars whose alternatives share a leaf-level prefix - e.g. TPTP's `<fof_atomic_formula> ::= <fof_plain_atomic_formula> | <fof_defined_atomic_formula>` where both alternatives can parse a leading term but only the second one (re-entered via `<fof_defined_infix_formula>`) carries the trailing `= rhs`."

ParseMany::usage = "ParseMany[p] matches zero or more p; result is the list."

ParseSome::usage = "ParseSome[p] matches one or more p; result is the list."

ParseOptional::usage = "ParseOptional[p] matches zero or one p; returns p's result or Missing[\"NoMatch\"]."

ParseBetween::usage = "ParseBetween[open, p, close] matches open, then p, then close; result is p's."

ParseSepBy::usage = "ParseSepBy[p, sep] matches zero or more p separated by sep; result is the list of p's results."

ParseSepBy1::usage = "ParseSepBy1[p, sep] matches one or more p separated by sep."

ParseChainLeft::usage = "ParseChainLeft[p, op] parses a left-associative chain: p, op, p, op, p, ..., folding op(prev, next) leftward."

ParseChainRight::usage = "ParseChainRight[p, op] parses a right-associative chain."

ParseOperatorTable::usage = "ParseOperatorTable[unit, levels] parses an operator-precedence expression grammar by Pratt-style binding-power climbing - a single left-to-right pass instead of a hand-written ParseChainLeft / ParseChainRight cascade. unit is the parser for an operand (an atom, a parenthesised sub-expression via ParseRecursive, a prefix-quantifier, ...). levels is a list of precedence levels, TIGHTEST binding first; each level is a list of operator specs {fixity, opParser} (a lone spec may stand in for a one-operator level) where fixity is \"InfixL\" | \"InfixR\" | \"Prefix\" | \"Postfix\" and opParser's RESULT is the combining function - binary for infix, unary for prefix / postfix - the same op-returns-a-function convention as ParseChainLeft. {\"InfixN\", opParser, combine} is a flat n-ary chain: a run of \"InfixN\" operators of one level sharing combine (or, without combine, the same operator) builds one node, combine[{operand1, operand2, ...}, {opResult1, ...}], or opResult1 @@ operands without combine - for a + b - c into one sum, or a < b <= c into one chain. {\"InfixN\", opParser, combine, nextParser} reads the chain's operators after the first with nextParser, for a chain whose later operators may follow what its first may not (a newline); its result stands in the operator results combine gets. {\"Ternary\", op1Parser, op2Parser} parses left op1 middle op2 right and gives op2's result applied to {left, middle, right}, left-associative; \"TernaryR\" is right-associative. \"InfixNone\" is non-associative: an operator of its level right after its right operand is no expression, as yacc's %nonassoc. Stays linear on grammars where a PEG choice over or / and / apply re-parses the shared leading operand and backtracks exponentially (e.g. TPTP THF). ParseOperatorTable[unit, levels, \"FinalOperand\" -> test] ends an expression that begins with an operand unit gives a result test gives True for: no operator takes it as its left operand there, while the operators around the expression still apply, as an error token ends what it begins. ParseOperatorTable[unit, levels, \"Stop\" -> p] ends the expression before p where p matches after an operand of its own, not of one an operator of it holds, for a middle that ends at an operator it may also hold, as CodeParser reads a ~f~ b's."

ParseLookahead::usage = "ParseLookahead[p] succeeds iff p would match at the current position, consuming nothing."

ParseNotFollowedBy::usage = "ParseNotFollowedBy[p] succeeds iff p would NOT match at the current position, consuming nothing."

ParseScoped::usage = "ParseScoped[label, p] runs p with label added to the scope: the list of the labels of the ParseScoped parsers around a parser, innermost last, {} where a parse begins. p's result is ParseScoped's. With ParseScope and ParseCondition a parser can match differently inside a construct, as a closing bracket that closes no group around it."
ParseScope::usage = "ParseScope[] gives the scope, the labels of the ParseScoped parsers around it, innermost last, consuming no input."
ParseCondition::usage = "ParseCondition[p, test] runs p and succeeds with its result where test applied to the result gives True, and fails where it does not: a parser of what a grammar alone cannot tell, as a name one table knows."
ParseTry::usage = "ParseTry[p] runs p; on failure, the input position is restored to where ParseTry started (no commitment to partial consumption). Use to opt back into full-backtracking semantics when PEG-ordered choice is too eager."

ParseRecursive::usage = "ParseRecursive[symbol] is a lazy reference to a parser bound to symbol; the symbol is looked up at parse time so cyclic / mutually-recursive grammars can be written without pre-declaring every node."

ParseAction::usage = "ParseAction[p, f] runs p and applies f to its result; f is splatted across the elements when p's result is a list."


Begin["`Private`"]


(* ::Section:: *)
(*Predicate*)

ParserCombinatorQ[_ParserCombinator] := True
ParserCombinatorQ[_] := False


(* ::Section:: *)
(*Constructors*)

(* Each Parse* function returns a ParserCombinator[type, args, opts]
	with type a String. The type strings are an open vocabulary;
	adding a combinator means adding a (constructor, interpret rule,
	colour, name) pair, not minting a new symbol. *)

ParseLiteral[s_String] := ParserCombinator["Literal", s, <||>]

ParseCharacter[pat_] := ParserCombinator["Character", pat, <||>]

ParseRegex[r_String] := ParserCombinator["Regex", r, <||>]

ParseSucceed[val_] := ParserCombinator["Succeed", val, <||>]

ParseFail[msg_] := ParserCombinator["Fail", msg, <||>]

ParsePosition[] := ParserCombinator["Position", {}, <||>]

ParseSequence[pc_ParserCombinator] := pc
ParseSequence[pcs__ParserCombinator] /; Length[{pcs}] >= 2 :=
	ParserCombinator["Sequence", flattenChildren["Sequence", {pcs}], <||>]

ParseChoice[pc_ParserCombinator] := pc
ParseChoice[pcs__ParserCombinator] /; Length[{pcs}] >= 2 :=
	ParserCombinator["Choice", flattenChildren["Choice", {pcs}], <||>]

ParseChoiceLongest[pc_ParserCombinator] := pc
ParseChoiceLongest[pcs__ParserCombinator] /; Length[{pcs}] >= 2 :=
	ParserCombinator["ChoiceLongest",
		flattenChildren["ChoiceLongest", {pcs}], <||>
	]

(* Flatten any direct-child ParserCombinator of the same type into the
	parent's args. Only flattens children with no extra options
	(avoid losing memoisation hints, source positions, etc.). *)
flattenChildren[targetType_String, pcs_List] :=
	Flatten[
		Replace[
			pcs,
			ParserCombinator[targetType, inner_List, <||>] :> inner,
			{1}
		],
		1
	]

ParseMany[pc_ParserCombinator] := ParserCombinator["Many", pc, <||>]
ParseSome[pc_ParserCombinator] := ParserCombinator["Some", pc, <||>]
ParseOptional[pc_ParserCombinator] := ParserCombinator["Optional", pc, <||>]

ParseBetween[open_ParserCombinator, p_ParserCombinator, close_ParserCombinator] :=
	ParserCombinator["Between", {open, p, close}, <||>]

ParseSepBy[p_ParserCombinator, sep_ParserCombinator] :=
	ParserCombinator["SepBy", {p, sep}, <||>]

ParseSepBy1[p_ParserCombinator, sep_ParserCombinator] :=
	ParserCombinator["SepBy1", {p, sep}, <||>]

ParseChainLeft[p_ParserCombinator, op_ParserCombinator] :=
	ParserCombinator["ChainLeft", {p, op}, <||>]

ParseChainRight[p_ParserCombinator, op_ParserCombinator] :=
	ParserCombinator["ChainRight", {p, op}, <||>]

(* Pratt operator-precedence table. unit parses an operand; levels is a
	list of precedence levels (tightest first), each a list of operator
	specs {fixity, opParser}. A lone {fixity, opParser} stands in for a
	single-operator level. See the "OperatorTable" interpret clause. *)
Options[ParseOperatorTable] = {"FinalOperand" -> None, "Stop" -> None}

ParseOperatorTable[unit_ParserCombinator, levels_List, opts : OptionsPattern[]] :=
	With[{normal = normalizeOpLevels[levels]},
		ParserCombinator["OperatorTable", {unit, normal},
			<|"Dispatch" -> operatorDispatch[normal], "FinalOperand" -> OptionValue["FinalOperand"], "Stop" -> OptionValue["Stop"]|>
		]
	]

normalizeOpLevels[levels_List] :=
	Replace[levels, spec : {_String, _ParserCombinator, ___} :> {spec}, {1}]

(* The table's specs, each {bindingPower, fixity, opParser, ...}, split
	into the prefix ones and the ones that continue an operand, each kept
	in table order and looked up by the character an operator there could
	begin with: <|"Prefix" -> {byCharacter, rest}, "Led" -> {byCharacter,
	rest}|>, rest being the specs whose first character cannot be told,
	which every character's list holds too. Built once, when the table is. *)
operatorDispatch[levels_List] :=
	Module[{n = Length[levels], specs},
		specs = Catenate @ MapIndexed[
			Function[{lvl, ix}, With[{bp = n - First[ix] + 1},
				Map[Join[{bp}, #] &, lvl]
			]],
			levels
		];
		<|
			"Prefix" -> byFirstCharacter[Select[specs, #[[2]] === "Prefix" &]],
			"Led"    -> byFirstCharacter[Select[specs, MatchQ[#[[2]], "InfixL" | "InfixR" | "InfixNone" | "InfixN" | "Ternary" | "TernaryR" | "Postfix"] &]],
			(* the chains whose later operators have a parser of their own,
				tried wherever the chain stands, whatever character is there *)
			"Next"   -> Select[specs, #[[2]] === "InfixN" && Length[#] >= 5 &]
		|>
	]

(* The specs an operator's first character can begin, by character, in the table's order, and the
	specs any character can begin: one pass files each spec's place under each of its first
	characters, and the specs of any character join every list. The table is a local of the
	Module, so the function over the characters holds its name, not its whole body. *)
byFirstCharacter[specs_List] :=
	Module[{all = specs, firsts = firstCharacters[#[[3]]] & /@ specs, any, starts, characters},
		any = Flatten[Position[firsts, All, {1}, Heads -> False]];
		starts = GroupBy[
			Catenate[MapIndexed[Function[{f, i}, If[ListQ[f], Thread[{DeleteDuplicates[f], First[i]}], {}]], firsts]],
			First -> Last
		];
		characters = Union @@ Cases[firsts, _List];
		{
			AssociationMap[Function[c, all[[Union[starts[c], any]]]], characters],
			all[[any]]
		}
	]

(* The characters input a parser matches can begin with, or All where that
	cannot be told (a regex, a recursion, a parser matching the empty
	string); a superset is safe, it only costs a try. *)
firstCharacters[ParserCombinator["Literal", s_String, _]] :=
	If[ s === "", All, {StringTake[s, 1]} ]
firstCharacters[ParserCombinator["Character", s_String, _]] := {s}
firstCharacters[ParserCombinator["Character", Verbatim[Alternatives][cs__String], _]] := {cs}
firstCharacters[ParserCombinator["Choice" | "ChoiceLongest", pcs_List, _]] :=
	unionOfFirsts[firstCharacters /@ pcs]
firstCharacters[ParserCombinator["Sequence", pcs_List, _]] := sequenceFirsts[pcs]
firstCharacters[ParserCombinator["Action", {p_, _}, _]] := firstCharacters[p]
firstCharacters[ParserCombinator["Scoped", {_, p_}, _]] := firstCharacters[p]
firstCharacters[ParserCombinator["Condition", {p_, _}, _]] := firstCharacters[p]
firstCharacters[ParserCombinator["Some" | "Lookahead" | "Try", p_, _]] := firstCharacters[p]
firstCharacters[ParserCombinator["Between", {open_, _, _}, _]] := firstCharacters[open]
firstCharacters[_] := All

(* a sequence begins where its first part that must consume does; a part
	that consumes nothing is skipped, and one that may (Optional, Many)
	adds its own characters to those of the rest *)
sequenceFirsts[{}] := All
sequenceFirsts[{ParserCombinator["NotFollowedBy" | "Position" | "Scope", _, _], rest___}] := sequenceFirsts[{rest}]
sequenceFirsts[{ParserCombinator["Optional" | "Many", p_, _], rest___}] :=
	unionOfFirsts[{firstCharacters[p], sequenceFirsts[{rest}]}]
sequenceFirsts[{p_, ___}] := firstCharacters[p]

unionOfFirsts[sets_List] := If[ MemberQ[sets, All], All, Union @@ sets ]

ParseLookahead[p_ParserCombinator] :=
	ParserCombinator["Lookahead", p, <||>]

ParseNotFollowedBy[p_ParserCombinator] :=
	ParserCombinator["NotFollowedBy", p, <||>]

ParseTry[p_ParserCombinator] :=
	ParserCombinator["Try", p, <||>]

ParseScoped[label_, p_ParserCombinator] :=
	ParserCombinator["Scoped", {label, p}, <||>]

ParseScope[] := ParserCombinator["Scope", {}, <||>]

ParseCondition[p_ParserCombinator, test_] :=
	ParserCombinator["Condition", {p, test}, <||>]

(* Recursive reference: hold the symbol so the user can write
	`expr = ParseLiteral["x"] | ParseLiteral["("] ~~ ParseRecursive[expr] ~~ ParseLiteral[")"]`
	without expr being evaluated (it's unbound at that moment). The symbol
	is looked up at parse time. *)
SetAttributes[ParseRecursive, HoldFirst]
ParseRecursive[s_Symbol] := ParserCombinator["Recursive", Hold[s], <||>]

ParseAction[pc_ParserCombinator, f_] :=
	ParserCombinator["Action", {pc, f}, <||>]


(* ::Section:: *)
(*Operator overloads*)

(* The pattern-special heads (Alternatives, Optional, Repeated,
	RepeatedNull) are ordinarily refused by SetDelayed and TagSetDelayed
	because the system treats them as pattern primitives. Wrapping
	the LHS head in Verbatim[...] sidesteps that interpretation and
	lets the UpValue install cleanly. StringExpression is not pattern-
	special and works without the wrap. *)

ParserCombinator /: StringExpression[pcs__ParserCombinator] := ParseSequence[pcs]

ParserCombinator /: Verbatim[Alternatives][pcs__ParserCombinator] := ParseChoice[pcs]

ParserCombinator /: Verbatim[Optional][pc_ParserCombinator] := ParseOptional[pc]

ParserCombinator /: Verbatim[Repeated][pc_ParserCombinator] := ParseSome[pc]

ParserCombinator /: Verbatim[RepeatedNull][pc_ParserCombinator] := ParseMany[pc]


(* ::Section:: *)
(*SubValue: call a ParserCombinator as a function*)

(* Restricted to String / List input so the SummaryBox internals (which
	apply pc to Hold-wrapped expressions during box rendering) don't
	trigger the parser and recurse. *)

ParserCombinator /: (pc : ParserCombinator[_, _, _])[input_String] :=
	Parse[pc, input]
ParserCombinator /: (pc : ParserCombinator[_, _, _])[input_List] :=
	Parse[pc, input]


(* ::Section:: *)
(*Information*)

(* Information[pc, "prop"] exposes the wrapper's structure without the
	user reaching into the (opaque) ParserCombinator[type, args, opts]
	layout by hand. "CompiledFunction" pulls the underlying
	CompiledCodeFunction out of a FunctionCompile-backed parser (or the
	instruction table out of a PEG-VM one); "Code" is the raw callable. *)

$parserCombinatorProperties = {"Type", "Arity", "Children", "Options",
	"Compiled", "Backend", "CompiledFunction", "Code", "Properties"
}

parserProperty[ParserCombinator[type_, _, _], "Type"] := type
parserProperty[ParserCombinator[_, args_, _], "Arity"] := arity[args]
parserProperty[ParserCombinator[_, args_, _], "Children"] := args
parserProperty[ParserCombinator[_, _, opts_], "Options"] := KeyDrop[opts, "Code"]
parserProperty[ParserCombinator[_, _, opts_], "Compiled"] := KeyExistsQ[opts, "Code"]
parserProperty[ParserCombinator[_, _, opts_], "Code"] := Lookup[opts, "Code", Missing["NotCompiled"]]
parserProperty[ParserCombinator[_, _, opts_], "Backend"] :=
	Which[
		! KeyExistsQ[opts, "Code"],
			Missing["NotCompiled"],
		! FreeQ[opts["Code"], _CompiledCodeFunction],
			"FunctionCompile",
		! FreeQ[opts["Code"], HoldPattern[pegMachine]],
			"PEGVM",
		True,
			"Interpretive"
	]
(* the compiled function: the embedded CompiledCodeFunction for the
	FunctionCompile backend (it appears applied, cf[input, pos], so match
	it as a head), or the callable "Code" closure otherwise. *)
parserProperty[ParserCombinator[_, _, opts_], "CompiledFunction"] :=
	If[! KeyExistsQ[opts, "Code"], Missing["NotCompiled"],
		FirstCase[opts["Code"], (h : _CompiledCodeFunction)[___] :> h, opts["Code"], Infinity]
	]
parserProperty[_, "Properties"] := $parserCombinatorProperties
parserProperty[_, other_] := Missing["UnknownProperty", other]

ParserCombinator /: Information[pc : ParserCombinator[_, _, _], prop_String] := parserProperty[pc, prop]
ParserCombinator /: Information[pc : ParserCombinator[_, _, _], props_List] := parserProperty[pc, #] & /@ props
ParserCombinator /: Information[pc : ParserCombinator[_, _, _]] :=
	Association[# -> parserProperty[pc, #] & /@ DeleteCases[$parserCombinatorProperties, "Properties"]]


(* ::Section:: *)
(*Top-level Parse / ParsePartial*)

(* $RecursionLimit is capped at a deliberately modest value: the
	recursive-descent interpreter nests several frames per grammar
	level, so input nested hundreds of levels deep can exhaust the
	stack. We bound it well below the segfault threshold and convert
	any overflow (TerminatedEvaluation) into a clean
	"too deeply nested" ParseError. The parser must always return a
	value - never a raw TerminatedEvaluation, never a crash. *)

$maxParseRecursion = 12000

(* The Block wraps ONLY the interpret call - we inspect the result
	OUTSIDE the raised-limit scope, where the limit is back to default
	and there's stack headroom to build the ParseError. (Doing the
	inspection inside the Block re-trips the limit before the
	conversion can run.) *)
(* "Memoize": packrat caching of nonterminal results, keyed by {rule, pos}.
	Off by default (zero overhead, identical behaviour); pass True for a
	grammar whose ordered choice re-parses a shared operand and backtracks
	(the THF blow-up), to make it run in linear time. Sound for PEG
	(deterministic), so it never changes the result - only the time/space
	trade (linear time, O(input x rules) space). A fresh memo is allocated
	per top-level parse. (No Automatic mode: deciding it would mean a
	FreeQ over the whole grammar tree per parse, which on a large grammar
	costs more than the parse it would speed up.) *)
Options[Parse] = {"Memoize" -> False}
Options[ParsePartial] = {"Memoize" -> False}

parseMemoInit[True, _] := <||>
parseMemoInit[_, _]    := None

Parse[pc_ParserCombinator, input_String, opts : OptionsPattern[]] :=
	Module[{r, len = StringLength[input],
			memo = parseMemoInit[OptionValue["Memoize"], pc]
	},
		r = Block[{$RecursionLimit = $maxParseRecursion, $parseMemo = memo, $inputCodes = inputCodes[input], $parseScope = {}},
			interpret[pc, input, 1]
		];
		Which[
			MatchQ[r, _TerminatedEvaluation],
				makeFailure[1, "<input within nesting limit>", "<input nested too deeply>"],
			MatchQ[r, _parseErr],
				errToFailure[r],
			r[[2]] != len + 1,
				makeFailure[r[[2]], "<end of input>", safeChar[input, r[[2]]]],
			True,
				r[[1]]
		]
	]

ParsePartial[pc_ParserCombinator, input_String, opts : OptionsPattern[]] :=
	Module[{r, memo = parseMemoInit[OptionValue["Memoize"], pc]},
		r = Block[{$RecursionLimit = $maxParseRecursion, $parseMemo = memo, $inputCodes = inputCodes[input], $parseScope = {}},
			interpret[pc, input, 1]
		];
		Which[
			MatchQ[r, _TerminatedEvaluation],
				makeFailure[1, "<input within nesting limit>", "<input nested too deeply>"],
			MatchQ[r, _parseErr],
				errToFailure[r],
			True,
				{r[[1]], StringDrop[input, r[[2]] - 1]}
		]
	]

(* Accept GrammarRules as an input grammar: lower to ParserCombinator. *)
Parse[g : HoldPattern[GrammarRules[_List, ___]], input_String, opts : OptionsPattern[]] :=
	Parse[lowerGrammarRules[g], input, opts]

ParsePartial[g : HoldPattern[GrammarRules[_List, ___]], input_String, opts : OptionsPattern[]] :=
	ParsePartial[lowerGrammarRules[g], input, opts]

ParserCompile[g : HoldPattern[GrammarRules[_List, ___]], opts___] :=
	ParserCompile[lowerGrammarRules[g], opts]

(* All parse failures surface as a Failure["ParseError", ...] so the
	built-in Confirm / ConfirmBy / Enclose machinery treats them as
	failures, while still carrying the structured "Position"/"Expected"/
	"Found" fields (accessible as f["Position"], etc.). *)
makeFailure[pos_, expected_, found_] := Failure["ParseError", <|
	"MessageTemplate" -> "Parse failed at position `Position`: expected `Expected`, found `Found`.",
	"MessageParameters" -> <|"Position" -> pos, "Expected" -> expected, "Found" -> found|>,
	"Position" -> pos, "Expected" -> expected, "Found" -> found
|>
]

(* what alternatives expected at the place, each once: two alternatives may begin with one token *)
errToFailure[parseErr[pos_, expected_, found_]] := makeFailure[pos, Replace[expected, list_List :> DeleteDuplicates[list]], found]

safeChar[input_, pos_] :=
	If[ pos > StringLength[input],
		"<end of input>",
		inputTake[input, pos, pos]
	]

(* The input's characters from a to b. Taking characters from a string
	that holds one past ASCII costs time in proportion to where they are
	[WL 15.0.0], which made reading such an input quadratic; Parse then
	reads the input's character codes, $inputCodes, instead. *)
$inputCodes = None

inputCodes[input_String] := With[{codes = ToCharacterCode[input]},
	If[ codes === {} || Max[codes] < 128, None, codes ]
]

inputTake[input_String, a_Integer, b_Integer] :=
	If[ $inputCodes === None, StringTake[input, {a, b}], FromCharacterCode[$inputCodes[[a ;; b]]] ]


(* ::Section:: *)
(*Linked lists*)

(* A linked list is {first, rest}, the empty one {}: a step of a loop that puts an item on one
	neither copies it nor writes over it. *)
linkedItems::usage = "linkedItems[list] gives the items of the linked list {first, {second, ... {}}}, the first first."
linkedItems[list_List] := First /@ Most[NestWhileList[Last, list, # =!= {} &]]

(* ::Section:: *)
(*Interpretive engine*)

(* The internal contract: interpret[pc, input, pos] returns either
		parseOk[result, newPos]    - success
		parseErr[pos, expected, found] - failure
	parseOk / parseErr are private internal heads.

	interpret itself is a thin depth-guarding wrapper around the
	per-combinator interpretDispatch clauses. The guard is a parser-
	level recursion bound: it counts nesting (every interpret call bumps
	the dynamically-scoped $parseDepth) and bails with a clean parseErr
	when the input is nested past $maxParseDepth. This is what keeps the
	parser from ever exhausting the WL stack on pathological input - a
	controlled return, not a $RecursionLimit trip (which unwinds past
	any catch and would leak a raw TerminatedEvaluation). *)

$maxParseDepth = 800

interpret[pc_, input_, pos_] :=
	Block[{$parseDepth = $parseDepth + 1},
		If[ $parseDepth > $maxParseDepth,
			parseErr[pos, "<input within nesting limit>", safeChar[input, pos]],
			interpretDispatch[pc, input, pos]
		]
	]

$parseDepth = 0

(* Packrat memo. None = disabled (no overhead). When Parse turns it on it
	is a fresh Association per top-level parse, keyed by {rule-symbol, pos};
	the Recursive clause caches each nonterminal's result at each position,
	which makes an ordered-choice PEG that re-parses a shared operand (the
	THF blow-up) linear without any grammar change. PEG is deterministic, so
	a (rule, pos) pair has one result and caching it is sound. *)
$parseMemo = None

(* compiled dispatch: if the options carry "Code", call it. *)
interpretDispatch[ParserCombinator[_, _, opts_Association], input_, pos_] /;
	KeyExistsQ[opts, "Code"] := opts["Code"][input, pos]

interpretDispatch[ParserCombinator["Literal", s_String, _], input_, pos_] :=
	Block[{len = StringLength[s]},
		If[ pos + len - 1 > StringLength[input],
			parseErr[pos, s, "<end of input>"],
			If[ inputTake[input, pos, pos + len - 1] === s,
				parseOk[s, pos + len],
				parseErr[pos, s, safeChar[input, pos]]
			]
		]
	]

interpretDispatch[ParserCombinator["Character", pat_, _], input_, pos_] :=
	If[ pos > StringLength[input],
		parseErr[pos, charPatName[pat], "<end of input>"],
		Block[{ch = inputTake[input, pos, pos]},
			If[ charMatchesQ[ch, pat],
				parseOk[ch, pos + 1],
				parseErr[pos, charPatName[pat], ch]
			]
		]
	]

(* Regex match anchored at the current position.  StringCases with
	StartOfString anchors the regex to the start of `remaining` (the
	un-consumed suffix), and the default greedy semantics give the longest
	match the regex allows.  Returns the matched substring and advances
	the position by its length; failure is a per-cell parseErr with the
	regex as the expected token. *)
(* The match is sought in a window of the input from the current position,
	not in all of the rest, which taking at every token made a long input
	quadratic; where a match reads its whole subject, the window bounds what
	each token costs. The window doubles while it cuts the input and the regex
	either finds no match or matches to its very end, so a token the window
	cut is seen whole; only a token longer than the window whose regex
	would also match a shorter prefix of it, by another alternative, could
	be taken short. *)
$regexWindow = 1024

interpretDispatch[ParserCombinator["Regex", r_String, _], input_, pos_] :=
	If[ regexLooksPastQ[r],
		regexMatchAt[r, input, pos, Infinity],
		regexMatchAt[r, input, pos, $regexWindow]
	]

(* A regex that looks past its match - a lookahead (?= or (?!, or an end
	anchor $, \z or \Z - would see the window's end as the input's, so it
	matches the whole rest. Decided once per regex: escapes are dropped
	(keeping \z and \Z), then bracket expressions, and what is left is
	searched. *)
regexLooksPastQ[r_String] := regexLooksPastQ[r] =
	StringContainsQ[
		StringReplace[
			StringReplace[r, "\\" ~~ c_ :> If[c === "z" || c === "Z", "\\z", "e"]],
			"[" ~~ Shortest[__] ~~ "]" -> "e"
		],
		"(?=" | "(?!" | "$" | "\\z"
	]

regexMatchAt[r_String, input_String, pos_Integer, window : (_Integer | Infinity)] :=
	Block[{length = StringLength[input], last, m, cut},
		last = Min[length, pos + window - 1];
		cut = last < length;
		m = If[ pos > length, Quiet @ StringCases["", StartOfString ~~ RegularExpression[r], 1],
			Quiet @ StringCases[inputTake[input, pos, last], StartOfString ~~ RegularExpression[r], 1]
		];
		Which[
			cut && MatchQ[m, {_String}] && StringLength[First[m]] === last - pos + 1,
				regexMatchAt[r, input, pos, 2 window],
			cut && ! MatchQ[m, {_String}] && ! regexFailureFinalQ[r, input, pos, window],
				regexMatchAt[r, input, pos, 2 window],
			MatchQ[m, {_String}],
				parseOk[First[m], pos + StringLength[First[m]]],
			True,
				parseErr[pos, "regex /" <> r <> "/", safeChar[input, pos]]
		]
	]

(* A regex that fails in a window could match given more input only when some
	match of it is longer than the window. That cannot be when the window's first
	character cannot begin a match, by the regex's first atom, or when no match of
	the regex is longer than the window. Most failures of a token's regex are of
	the first kind, at the first character, and taking a wider window for them made
	each failure cost the whole rest of the input. *)
regexFailureFinalQ[r_String, input_String, pos_Integer, window_Integer] :=
	With[{first = regexFirstAtom[r]},
		(StringQ[first] && ! StringMatchQ[inputTake[input, pos, pos], RegularExpression[first]]) ||
			regexMaxLength[r] <= window
	]

(* The regex that matches the one character a match of r begins with, r's
	leading flags with it, or None where that cannot be told: an anchor, a
	lookaround, a back reference, or a regex that may match nothing. A group is
	told by its body, an alternation by its alternatives, and an atom that may
	match nothing by it and what follows its repeat. *)
regexFirstAtom::usage = "regexFirstAtom[r] gives the regex of the one character a match of r begins with, r's leading flags its own, or \
None where that cannot be told."
regexFirstAtom[r_String] := regexFirstAtom[r] = With[{flags = First[StringCases[r, StartOfString ~~ f : ("(?" ~~ ("i" | "m" | "s" | "x") .. ~~ ")") :> f, 1], ""]},
	{rest = StringDrop[r, StringLength[flags]]},
	flaggedAtom[flags, rest, regexAtomOf[flags, rest]]
]

regexAtomOf::usage = "regexAtomOf[flags, rest] gives {the regex of the first character of the regex rest, the flags its own, the length \
of the atom, the group or the alternation it begins with}, or None for an anchor, a lookaround, a repeat or a back reference."
regexAtomOf[flags_String, rest_String] := Which[
	rest === "",
		None,
	regexTopLevelAlternationQ[rest],
		With[{bar = NestWhile[alternationScan, {rest, Characters[rest], 1, 0, False}, alternationScanGoesOnQ][[3]] - 1},
			With[{a = regexFirstAtom[flags <> StringTake[rest, bar - 1]], b = regexFirstAtom[flags <> StringDrop[rest, bar]]},
				If[StringQ[a] && StringQ[b], {"(?:" <> a <> "|" <> b <> ")", StringLength[rest]}, None]
			]
		],
	StringStartsQ[rest, "(?:" | "(?>"] || (StringStartsQ[rest, "("] && ! StringStartsQ[rest, "(?"]),
		With[{scan = NestWhile[alternationScan, {rest, Characters[rest], 2, 1, False}, #[[4]] > 0 && #[[3]] <= StringLength[rest] &],
				open = If[StringStartsQ[rest, "(?"], 3, 1]
		},
			With[{body = If[scan[[4]] > 0, None, regexFirstAtom[flags <> StringTake[rest, {open + 1, scan[[3]] - 2}]]]},
				If[StringQ[body], {body, scan[[3]] - 1}, None]
			]
		],
	StringStartsQ[rest, "["],
		With[{b = regexBracketExpression[rest]}, If[StringQ[b], {flags <> b, StringLength[b]}, None]],
	StringStartsQ[rest, "\\"],
		Which[
			StringStartsQ[rest, "\\x{" | "\\p{" | "\\P{"] && StringContainsQ[rest, "}"],
				With[{escape = First[StringCases[rest, StartOfString ~~ x : ("\\" ~~ ("x" | "p" | "P") ~~ "{" ~~ Shortest[___] ~~ "}") :> x, 1]]},
					{flags <> escape, StringLength[escape]}
				],
			StringLength[rest] >= 2 && ! StringMatchQ[StringTake[rest, {2}], DigitCharacter | Alternatives @@ Characters["bBAzZGKXRxupPNQEkgco"]],
				{flags <> StringTake[rest, 2], 2},
			True,
				None
		],
	StringContainsQ["()|*+?{}^$", StringTake[rest, 1]],
		None,
	True,
		{flags <> StringTake[rest, 1], 1}
]

flaggedAtom::usage = "flaggedAtom[flags, rest, atom] gives the regex of the first character of the regex rest from its first atom \
{regex, length}, with that of what follows the atom's repeat where the repeat may match nothing, or None."
flaggedAtom[_String, _String, None] := None
flaggedAtom[flags_String, rest_String, {atom_String, length_Integer}] := With[{after = StringDrop[rest, length]},
	If[ StringStartsQ[after, "?" | "*" | "{0"],
		With[{next = regexFirstAtom[flags <> StringDrop[after,
				StringLength[First[StringCases[after, StartOfString ~~ q : (("?" | "*" | ("{" ~~ Shortest[___] ~~ "}")) ~~ RepeatedNull["+" | "?", 1]) :> q, 1]]]
			]]},
			If[StringQ[next], "(?:" <> atom <> "|" <> next <> ")", None]
		],
		atom
	]
]

(* the bracket expression r begins with, [...] or [^...] with escapes and POSIX classes inside, or
	None: a scan over the state {r, its characters, where it goes on, its end, Missing[] while it
	scans} *)
regexBracketExpression::usage = "regexBracketExpression[r] gives the bracket expression r begins with, or None."
regexBracketExpression[r_String] := With[{characters = Characters[r]},
	{start = 2 + Boole[Length[characters] >= 2 && characters[[2]] === "^"]},
	{first = start + Boole[start <= Length[characters] && characters[[start]] === "]"]},
	Replace[Last @ NestWhile[bracketScan, {r, characters, first, Missing[]}, bracketScanGoesOnQ], {end_Integer :> StringTake[r, end], _ :> None}]
]

bracketScanGoesOnQ::usage = "bracketScanGoesOnQ[state] is True while the scan of a bracket expression has found neither its end nor a \
POSIX class not closed, and has characters left."
bracketScanGoesOnQ[{_String, characters_List, at_Integer, Missing[]}] := at <= Length[characters]
bracketScanGoesOnQ[_List] := False

bracketScan::usage = "bracketScan[state] gives the scan's state after the character, the escape or the POSIX class at its place."
bracketScan[{r_String, characters_List, at_Integer, Missing[]}] := Which[
	characters[[at]] === "\\",
		{r, characters, at + 2, Missing[]},
	characters[[at]] === "[" && at < Length[characters] && characters[[at + 1]] === ":",
		Replace[StringPosition[StringDrop[r, at], ":]", 1], {
			{} :> {r, characters, at, None},
			{{_Integer, close_Integer}} :> {r, characters, at + close + 1, Missing[]}
		}],
	characters[[at]] === "]",
		{r, characters, at, at},
	True,
		{r, characters, at + 1, Missing[]}
]

(* whether r has a | outside its groups and bracket expressions: a scan over the state {r, its
	characters, where it goes on, the depth of its groups, whether one is found} *)
regexTopLevelAlternationQ::usage = "regexTopLevelAlternationQ[r] is True where r has a | outside its groups and bracket expressions."
regexTopLevelAlternationQ[r_String] := Last @ NestWhile[alternationScan, {r, Characters[r], 1, 0, False}, alternationScanGoesOnQ]

alternationScanGoesOnQ::usage = "alternationScanGoesOnQ[state] is True while no top-level | is found and characters are left."
alternationScanGoesOnQ[{_String, characters_List, at_Integer, _Integer, found_}] := !found && at <= Length[characters]

alternationScan::usage = "alternationScan[state] gives the scan's state after the character, the escape or the bracket expression at its \
place."
alternationScan[{r_String, characters_List, at_Integer, depth_Integer, _}] := Switch[characters[[at]],
	"\\",
		{r, characters, at + 2, depth, False},
	"[",
		{r, characters, at + Replace[regexBracketExpression[StringDrop[r, at - 1]], {b_String :> StringLength[b], _ :> 1}], depth, False},
	"(",
		{r, characters, at + 1, depth + 1, False},
	")",
		{r, characters, at + 1, depth - 1, False},
	"|",
		{r, characters, at + 1, depth, depth === 0},
	_,
		{r, characters, at + 1, depth, False}
]

(* A bound on the length of a match of r, Infinity for an unbounded repeat or a
	back reference: each character of r's source matches at most one character
	in each repetition its bounded repeats allow. *)
regexMaxLength[r_String] := regexMaxLength[r] = Module[{plain},
	plain = StringReplace[StringReplace[r, "\\" ~~ c_ :> If[DigitQ[c] || MemberQ[{"k", "g", "X"}, c], "\\1", "e"]],
		"[" ~~ Shortest[__] ~~ "]" -> "e"
	];
	If[ StringContainsQ[plain, "*" | "+" | ("{" ~~ DigitCharacter .. ~~ ",}") | "\\1"],
		Infinity,
		StringLength[r] * Times @@ Map[FromDigits, StringCases[plain, {
			"{" ~~ DigitCharacter .. ~~ "," ~~ n : (DigitCharacter ..) ~~ "}" :> n,
			"{" ~~ n : (DigitCharacter ..) ~~ "}" :> n
		}]]
	]
]

(* Semantic GrammarToken[type] dispatch: consume a word-ish run from the
	current position and feed it to Interpreter[type].  Letters, digits,
	hyphens, apostrophes, periods are part of the run; whitespace ends it.
	On interpretation failure the parser fails so PEG alternatives can
	continue.  Multi-word entities aren't handled here - compose them with
	FixedOrder or DelimitedSequence at the rule level. *)
interpretDispatch[ParserCombinator["InterpreterSlot", type_String, _], input_, pos_] :=
	Block[{remaining, m},
		remaining = If[ pos > StringLength[input], "", inputTake[input, pos, StringLength[input]] ];
		m = Quiet @ StringCases[
			remaining,
			StartOfString ~~ RegularExpression["[A-Za-z0-9][A-Za-z0-9_'.\\-]*"],
			1
		];
		If[ ! MatchQ[m, {_String}],
			parseErr[pos, "GrammarToken[\"" <> type <> "\"]", safeChar[input, pos]],
			Block[{s = First[m], r},
				r = Quiet @ Check[Interpreter[type][s], $Failed];
				If[ FailureQ[r] || r === $Failed,
					parseErr[pos, "GrammarToken[\"" <> type <> "\"] (no match for " <> s <> ")", s],
					parseOk[r, pos + StringLength[s]]
				]
			]
		]
	]

(* Match a single character against a class. Literal-string classes
	compare by equality (NOT StringMatchQ - that treats "*", "@", "\\"
	as wildcards / metacharacters, so e.g. ParseCharacter["*"] would
	match any character). Alternatives recurse so a mixed class like
	LetterCharacter | "*" works correctly. Named classes
	(LetterCharacter, DigitCharacter, CharacterRange, ...) fall through
	to StringMatchQ, which is correct for them. *)
(* The characters of the classes string patterns name, as Wolfram 15 matches them:
	characterClassRuns of CharacterClassRuns.wl, which the engine of string patterns loads too. *)
Get[FileNameJoin[{DirectoryName[$InputFileName], "CharacterClassRuns.wl"}]];

charMatchesQ[ch_String, s_String] := ch === s
charMatchesQ[ch_String, Verbatim[Alternatives][pats__]] :=
	AnyTrue[{pats}, charMatchesQ[ch, #] &]
(* _?test: the test applied to the character itself, not by StringMatchQ *)
charMatchesQ[ch_String, Verbatim[PatternTest][Verbatim[_], test_]] := TrueQ[test[ch]]
charMatchesQ[ch_String, pat_] := StringMatchQ[ch, pat]

interpretDispatch[ParserCombinator["Succeed", val_, _], _, pos_] :=
	parseOk[val, pos]

(* zero-width: yield the current position, consume nothing *)
interpretDispatch[ParserCombinator["Position", _, _], _, pos_] :=
	parseOk[pos, pos]

interpretDispatch[ParserCombinator["Fail", msg_, _], _, pos_] :=
	parseErr[pos, msg, ""]

(* A sequence reads its parsers in turn, the first failure its own: a Fold over {the values read, a
	linked list, where it goes on}, left at a failure by a tagged Throw. *)
interpretDispatch[ParserCombinator["Sequence", pcs_List, _], input_, pos_] := Catch[
	sequenceResult @ Fold[sequenceStep[input, #1, #2] &, {{}, pos}, pcs],
	sequenceStep
]

sequenceStep::usage = "sequenceStep[input, {values, cur}, p] gives the values read with p's at cur, and where it goes on, or Throws p's \
failure."
sequenceStep[input_, {values_List, cur_}, p_] := Replace[interpret[p, input, cur], {
	failure_parseErr :> Throw[failure, sequenceStep],
	parseOk[value_, next_] :> {{value, values}, next}
}]

sequenceResult::usage = "sequenceResult[{values, cur}] gives the values a sequence read, in order, and where it goes on."
sequenceResult[{values_List, cur_}] := parseOk[Reverse[linkedItems[values]], cur]

(* A choice reads its parsers in turn, the first match its own, left by a tagged Throw; where none
	matches, the failure that reached furthest. *)
interpretDispatch[ParserCombinator["Choice", pcs_List, _], input_, pos_] := Catch[
	furthestFailure[choiceAttempt[input, pos, #] & /@ pcs],
	choiceAttempt
]

choiceAttempt::usage = "choiceAttempt[input, pos, p] gives p's failure at pos, or Throws its match."
choiceAttempt[input_, pos_, p_] := Replace[interpret[p, input, pos], success_parseOk :> Throw[success, choiceAttempt]]

errorPosition::usage = "errorPosition[failure] gives where a parse failure is."
errorPosition[parseErr[position_, _, _]] := position

errorExpected::usage = "errorExpected[failure] gives what a parse failure expected."
errorExpected[parseErr[_, expected_, _]] := expected

errorFound::usage = "errorFound[failure] gives what a parse failure found."
errorFound[parseErr[_, _, found_]] := found

furthestFailure::usage = "furthestFailure[failures] gives the failure at the furthest place of the failures, what they all expected there \
joined."
furthestFailure[failures_List] := With[{furthest = Max[errorPosition /@ failures]},
	{atFurthest = Select[failures, errorPosition[#] === furthest &]},
	parseErr[furthest, Flatten[errorExpected /@ atFurthest], errorFound[First[atFurthest]]]
]

(* Run every alternative, then commit to the one that consumed the
	most input. The Choice combinator above stops at the first match -
	correct for PEG, wrong for grammars whose alternatives share a
	leaf-level prefix and only differ in what comes AFTER that prefix
	(TPTP's atomic-formula / cnf-literal rules are the canonical
	example). Ties between equal-length successes resolve to the first
	listed alternative, mirroring PEG's left-bias. *)
interpretDispatch[ParserCombinator["ChoiceLongest", pcs_List, _], input_, pos_] := longestResult[interpret[#, input, pos] & /@ pcs]

longestResult::usage = "longestResult[results] gives the match of the results that reaches furthest, the first of them, else the \
furthest failure."
longestResult[results_List] /; MemberQ[results, _parseOk] := First @ MaximalBy[Cases[results, _parseOk], parsedEnd]
longestResult[results_List] := furthestFailure[Cases[results, _parseErr]]

parsedEnd::usage = "parsedEnd[match] gives where a parse match ends."
parsedEnd[parseOk[_, end_]] := end

(* Many, Some and SepBy repeat a parser while it matches and goes past where the match before it
	began: a match of nothing is taken once, after one of something. Each is a NestWhile over the
	state {parser, separator, input, where it goes on, where the last match began, the values
	matched, a linked list, the next attempt}, the parsers and the input in the state, where Wolfram
	15 does not walk them at each step. *)
interpretDispatch[ParserCombinator["Many", p_, _], input_, pos_] := repeatedResult @ NestWhile[
	repeatedStep,
	{p, None, input, pos, pos - 1, {}, interpret[p, input, pos]},
	repeatedGoesOnQ
]

interpretDispatch[ParserCombinator["Some", p_, _], input_, pos_] := someResult[p, input, pos, interpret[p, input, pos]]

someResult::usage = "someResult[p, input, pos, first] gives the matches of p from pos on, at least one, first the first attempt's result."
someResult[_, _, _, failure_parseErr] := failure
someResult[p_, input_, pos_Integer, parseOk[value_, next_Integer]] := repeatedResult[
	NestWhile[repeatedStep, {p, None, input, next, pos, {value, {}}, interpret[p, input, next]}, repeatedGoesOnQ]
]


interpretDispatch[ParserCombinator["Optional", p_, _], input_, pos_] := Replace[interpret[p, input, pos], _parseErr :> parseOk[Missing["NoMatch"], pos]]

interpretDispatch[ParserCombinator["Between", {open_, p_, close_}, _], input_, pos_] := betweenResult[
	interpret[open, input, pos],
	Function[after, interpret[p, input, after]],
	Function[after, interpret[close, input, after]]
]

betweenResult::usage = "betweenResult[opened, inner, closer] gives the value inside a match of open, p and close, or the failure of the \
first of them that fails, opened the result of open and inner and closer the attempts of p and close at a place."
betweenResult[failure_parseErr, _, _] := failure
betweenResult[parseOk[_, after_Integer], inner_, closer_] := Replace[inner[after], {
	parseOk[value_, next_Integer] :> Replace[closer[next], parseOk[_, end_Integer] :> parseOk[value, end]],
	failure_parseErr :> failure
}]

interpretDispatch[ParserCombinator["Action", {p_, f_}, _], input_, pos_] :=
	Replace[interpret[p, input, pos], parseOk[value_, next_] :> parseOk[If[ListQ[value], f @@ value, f[value]], next]]

(* SepBy and SepBy1: zero or one or more of p separated by sep, each step a sep and then p. *)
interpretDispatch[ParserCombinator["SepBy", {p_, sep_}, _], input_, pos_] := sepByResult[p, sep, input, pos, interpret[p, input, pos]]

sepByResult::usage = "sepByResult[p, sep, input, pos, first] gives the matches of p separated by sep from pos on, none where first, the \
first attempt's result, failed."
sepByResult[_, _, _, pos_Integer, _parseErr] := parseOk[{}, pos]
sepByResult[p_, sep_, input_, pos_Integer, parseOk[value_, next_Integer]] := repeatedResult[
	NestWhile[repeatedStep, {p, sep, input, next, pos, {value, {}}, separatedAttempt[p, sep, input, next]}, repeatedGoesOnQ]
]

separatedAttempt::usage = "separatedAttempt[p, sep, input, cur] gives the match of sep and then p at cur, or the failure of either."
separatedAttempt[p_, sep_, input_, cur_Integer] := Replace[interpret[sep, input, cur], parseOk[_, after_Integer] :> interpret[p, input, after]]

repeatedGoesOnQ::usage = "repeatedGoesOnQ[state] is True where the state's next attempt matched and ends past where the last match began."
repeatedGoesOnQ[{_, _, _, _, lastSawn_Integer, _, parseOk[_, next_Integer]}] := next > lastSawn
repeatedGoesOnQ[_List] := False

repeatedStep::usage = "repeatedStep[state] gives the state with its next attempt's value taken, and the attempt after it."
repeatedStep[{p_, None, input_, cur_Integer, _Integer, values_List, parseOk[value_, next_Integer]}] :=
	{p, None, input, next, cur, {value, values}, interpret[p, input, next]}
repeatedStep[{p_, sep_, input_, cur_Integer, _Integer, values_List, parseOk[value_, next_Integer]}] :=
	{p, sep, input, next, cur, {value, values}, separatedAttempt[p, sep, input, next]}

repeatedResult::usage = "repeatedResult[state] gives the values a repetition matched, in order, and where it goes on."
repeatedResult[{_, _, _, cur_Integer, _Integer, values_List, _}] := parseOk[Reverse[linkedItems[values]], cur]

interpretDispatch[ParserCombinator["SepBy1", {p_, sep_}, _], input_, pos_] := Replace[
	interpret[ParserCombinator["SepBy", {p, sep}, <||>], input, pos],
	parseOk[{}, _] :> parseErr[pos, "at least one occurrence", safeChar[input, pos]]
]

(* ChainLeft and ChainRight read p, then an operator and p while both match; the operator's result
	is the binary function that combines the operands, folded to the left or to the right. *)
interpretDispatch[ParserCombinator["ChainLeft", {p_, op_}, _], input_, pos_] := chainResult["Left", p, op, input, interpret[p, input, pos]]

interpretDispatch[ParserCombinator["ChainRight", {p_, op_}, _], input_, pos_] := chainResult["Right", p, op, input, interpret[p, input, pos]]

chainResult::usage = "chainResult[side, p, op, input, first] gives the chain of p and op from the first attempt's match on, folded to the \
side, or the first attempt's failure."
chainResult[_String, _, _, _, failure_parseErr] := failure
chainResult[side_String, p_, op_, input_, parseOk[value_, next_Integer]] := chainFolded[side, NestWhile[
	chainStep,
	{p, op, input, next, {value, {}}, {}, chainAttempt[p, op, input, next]},
	chainGoesOnQ
]]

chainAttempt::usage = "chainAttempt[p, op, input, cur] gives {the operator's result, p's result} of an operator and p at cur, or None."
chainAttempt[p_, op_, input_, cur_Integer] := Replace[interpret[op, input, cur], {
	parseOk[f_, after_Integer] :> Replace[interpret[p, input, after], {r_parseOk :> {f, r}, _ :> None}],
	_ :> None
}]

chainGoesOnQ::usage = "chainGoesOnQ[state] is True where the chain's next attempt matched."
chainGoesOnQ[{_, _, _, _, _, _, attempt_}] := attempt =!= None

chainStep::usage = "chainStep[state] gives the chain's state with the next operator and operand taken, and the attempt after them."
chainStep[{p_, op_, input_, _Integer, values_List, operators_List, {f_, parseOk[value_, next_Integer]}}] :=
	{p, op, input, next, {value, values}, {f, operators}, chainAttempt[p, op, input, next]}

chainFolded::usage = "chainFolded[side, state] gives the chain's operands combined by its operators, to the left or to the right, and \
where it goes on."
chainFolded["Left", {_, _, _, cur_Integer, values_List, operators_List, _}] := With[{operands = Reverse[linkedItems[values]]},
	parseOk[Fold[#2[[1]][#1, #2[[2]]] &, First[operands], Transpose[{Reverse[linkedItems[operators]], Rest[operands]}]], cur]
]
chainFolded["Right", {_, _, _, cur_Integer, values_List, operators_List, _}] := With[{operands = Reverse[linkedItems[values]]},
	parseOk[Fold[#2[[1]][#2[[2]], #1] &, Last[operands], Reverse[Transpose[{Reverse[linkedItems[operators]], Most[operands]}]]], cur]
]

(* OperatorTable: Pratt / precedence-climbing dispatch.
	args = {unit, levels}. levels is tightest-first; each level is a list of
	operator specs {fixity, opParser}. Precedence is the level position
	(level 1 binds tightest). opParser's RESULT is the combining function
	(binary for "InfixL"/"InfixR", unary for "Prefix"/"Postfix"), the same
	op-returns-a-function convention as ChainLeft.

	One nud/led loop replaces the hand-cascaded ChainLeft/ChainRight tower:
	the leading operand is parsed ONCE, then operators are consumed left to
	right while their left binding power exceeds the caller's rbp. That is
	what turns the THF or/and/apply re-parse blow-up (O(3^depth)) into a
	single linear pass. nud/climb are Module-local mutually-recursive
	helpers; climb carries the same $parseDepth guard as interpret so deep
	right-nesting returns a clean parseErr instead of tripping
	$RecursionLimit. *)
(* The table's unit, dispatch, final-operand test and input, for the
	functions of its climb. They are dynamic, and those functions top-level,
	so no Module holds the grammar in its body: a Module renames its
	variables by going through its body, and a body that held the table's
	unit and levels cost the size of the grammar at each operand. *)
interpretDispatch[ParserCombinator["OperatorTable", {unit_, levels_List}, opts_], input_, pos_] :=
	Block[{$opUnit = unit, $opDispatch = Lookup[opts, "Dispatch", operatorDispatch[levels]],
			$opFinal = Lookup[opts, "FinalOperand", None], $opStop = Lookup[opts, "Stop", None], $opInput = input, $opLength = StringLength[input]
	},
		opClimb[0, pos]
	]

(* the specs of a kind ("Prefix" or "Led") whose operator could begin at p,
	in table order *)
opSpecsAt[kind_, p_] := With[{d = $opDispatch[kind]},
	If[ p > $opLength, d[[2]], Lookup[d[[1]], inputTake[$opInput, p, p], d[[2]]] ]
]

(* the first of the specs whose operator matches at p: {its spec, the operator's result}, or
	noOperator *)
firstOperatorAt::usage = "firstOperatorAt[specs, p] gives {the first spec of specs whose operator matches at p, its result}, or noOperator."
firstOperatorAt[specs_List, p_] := Catch[
	Scan[With[{r = interpret[#[[3]], $opInput, p]}, If[MatchQ[r, _parseOk], Throw[{#, r}, firstOperatorAt]]] &, specs];
	noOperator,
	firstOperatorAt
]

(* null denotation: try the prefix operators (table order), else fall
	through to the operand parser. *)
opNud::usage = "opNud[p] gives the operand of the table at p: a prefix operator and its operand, or the table's unit."
opNud[p_] := prefixResult[firstOperatorAt[opSpecsAt["Prefix", p], p], p]

prefixResult::usage = "prefixResult[hit, p] gives the prefix operator's hit and its operand, or the table's unit at p where there is none."
prefixResult[noOperator, p_] := interpret[$opUnit, $opInput, p]
prefixResult[{spec_List, parseOk[fn_, opEnd_]}, _] := Replace[opClimb[First[spec], opEnd], parseOk[operand_, end_] :> parseOk[fn[operand], end]]

(* leftmost led operator whose binding power beats rbp, if any, where the table's stop does not
	match first. *)
opTryOps::usage = "opTryOps[rbp, p, stop] gives {the first led spec whose binding power beats rbp and whose operator matches at p, its \
result}, or noOperator, as where stop, a parser or None, matches at p."
opTryOps[rbp_, p_, stop_] := If[ stop =!= None && MatchQ[interpret[stop, $opInput, p], _parseOk],
	noOperator,
	firstOperatorAt[Select[opSpecsAt["Led", p], First[#] > rbp &], p]
]

(* The climb from p: the operand there, then each led operator whose binding power beats rbp, and
	its right side, as a NestWhile over {the left side read, the next operator, rbp, stop}. The
	table's stop holds for the climb it begins alone: the climbs of the operands its operators
	hold have none. *)
opClimb::usage = "opClimb[rbp, p] gives the expression of the table from p on, its operators binding tighter than rbp."
opClimb[rbp_, p_] := With[{stop = $opStop}, Block[{$parseDepth = $parseDepth + 1, $opStop = None},
	If[$parseDepth > $maxParseDepth,
		parseErr[p, "<input within nesting limit>", safeChar[$opInput, p]],
		climbFrom[rbp, opNud[p], stop]
	]
]]

climbFrom::usage = "climbFrom[rbp, left, stop] gives the left side left with the led operators after it that bind tighter than rbp, up \
to where stop matches."
climbFrom[_, failure_parseErr, _] := failure
climbFrom[_, left_parseOk, _] /; $opFinal =!= None && TrueQ[$opFinal[First[left]]] := left
climbFrom[rbp_, left : parseOk[_, cur_], stop_] := First @ NestWhile[climbStep, {left, opTryOps[rbp, cur, stop], rbp, stop}, climbGoesOnQ]

climbGoesOnQ::usage = "climbGoesOnQ[{left, hit, rbp, stop}] is True where the left side was read and an operator follows it."
climbGoesOnQ[{_parseOk, hit_, _, _}] := hit =!= noOperator
climbGoesOnQ[_List] := False

climbStep::usage = "climbStep[{left, hit, rbp, stop}] gives the left side with the operator of hit and its right side, and the next \
operator; a failure where a non-associative operator follows one of its level."
climbStep[{parseOk[left_, _], {spec_List, parseOk[fn_, opEnd_]}, rbp_, stop_}] := With[{next = ledResult[spec, left, fn, opEnd]},
	With[{hit = Replace[next, {parseOk[_, end_] :> opTryOps[rbp, end, stop], _ :> noOperator}]},
		If[ spec[[2]] === "InfixNone" && MatchQ[hit, {{First[spec], "InfixNone", ___}, _}],
			{parseErr[next[[2]], "<an operator of another level than the non-associative one before>", safeChar[$opInput, next[[2]]]], noOperator, rbp, stop},
			{next, hit, rbp, stop}
		]
	]
]

ledResult::usage = "ledResult[spec, left, fn, opEnd] gives the left side left with the led operator of spec, its result fn, and the right \
side from opEnd on."
ledResult[spec_List, left_, fn_, opEnd_] := Switch[spec[[2]],
	"Postfix",
		parseOk[fn[left], opEnd],
	"InfixN",
		opChain[spec, left, fn, opEnd],
	"Ternary" | "TernaryR",
		opTernary[spec, left, opEnd],
	_,
		Replace[opClimb[If[spec[[2]] === "InfixR", First[spec] - 1, First[spec]], opEnd], parseOk[right_, end_] :> parseOk[fn[left, right], end]]
]

(* An n-ary chain: an "InfixN" operator, then its operand, then each
	further "InfixN" operator of the same level that shares the chain's
	combining function (or, without one, is the same operator) and its
	operand; combine[operands, operatorResults] builds the node, or the
	first operator's result applied to the operands when the spec has no
	combine. A chain whose first spec has a parser for its later operators
	reads each of them with that parser of its spec. The chain is a
	NestWhile over {the operands read, the operators' results, both linked
	lists, where it goes on, the next operator and its operand}. *)
opChain::usage = "opChain[s, left, first, opEnd] gives the chain of the InfixN spec s from left, its first operator's result first, its \
operand from opEnd on."
opChain[s_, left_, first_, opEnd_] := chainOf[s, left, first, opClimb[First[s], opEnd]]

chainOf::usage = "chainOf[s, left, first, right] gives the chain of the spec s from left, its first operator's result first and its \
first right operand's result right."
chainOf[_, _, _, failure_parseErr] := failure
chainOf[s_, left_, first_, parseOk[right_, cur_]] := chainNode @ NestWhile[
	chainLinkStep,
	{s, {right, {left, {}}}, {first, {}}, cur, chainLinkAt[s, cur]},
	chainLinkGoesOnQ
]

chainKey::usage = "chainKey[spec] gives what tells the operators of one chain: its combining function, or its operator."
chainKey[spec_List] := If[Length[spec] >= 4, {"Combine", spec[[4]]}, {"Operator", spec[[3]]}]

chainLinkAt::usage = "chainLinkAt[s, cur] gives {the next operator's result, its operand's result} of the chain of s at cur, or None \
where none goes on."
chainLinkAt[s_, cur_] := Replace[
	Catch[
		Scan[
			With[{r = interpret[chainOperatorParser[#], $opInput, cur]}, If[MatchQ[r, _parseOk], Throw[r, chainLinkAt]]] &,
			Select[If[Length[s] >= 5, $opDispatch["Next"], opSpecsAt["Led", cur]], chainMemberQ[s, #] &]
		];
		None,
		chainLinkAt
	],
	r_parseOk :> linkWith[s, r]
]

chainOperatorParser::usage = "chainOperatorParser[t] gives the parser of the operators after the first of a chain of the spec t: its \
fifth part, else its operator."
chainOperatorParser[t_List] := If[Length[t] >= 5, t[[5]], t[[3]]]

chainMemberQ::usage = "chainMemberQ[s, t] is True where the spec t continues the chain of the spec s: of its level, InfixN and of its \
key."
chainMemberQ[s_List, t_List] := First[t] === First[s] && t[[2]] === "InfixN" && chainKey[t] === chainKey[s]

linkWith::usage = "linkWith[s, operator] gives {the operator's result, the operand after it} of the chain of s."
linkWith[s_, parseOk[result_, after_]] := {result, opClimb[First[s], after]}

chainLinkGoesOnQ::usage = "chainLinkGoesOnQ[state] is True where the chain's next link was read, or failed in its operand."
chainLinkGoesOnQ[{_, _, _, _, None}] := False
chainLinkGoesOnQ[{_, _, _, _, {_, _parseErr}}] := True
chainLinkGoesOnQ[{_, _, _, _, {_, _parseOk}}] := True

chainLinkStep::usage = "chainLinkStep[state] gives the chain's state with its next link taken, or its operand's failure."
chainLinkStep[{s_, operands_List, results_List, _, {_, failure_parseErr}}] := {s, operands, results, failure, None}
chainLinkStep[{s_, operands_List, results_List, _, {result_, parseOk[operand_, next_]}}] :=
	{s, {operand, operands}, {result, results}, next, chainLinkAt[s, next]}

chainNode::usage = "chainNode[state] gives the chain's node and where it goes on, or the failure of one of its operands."
chainNode[{_, _, _, failure_parseErr, _}] := failure
chainNode[{s_, operands_List, results_List, cur_, _}] := With[{values = Reverse[linkedItems[operands]], combined = Reverse[linkedItems[results]]},
	parseOk[If[Length[s] >= 4, s[[4]][values, combined], First[combined] @@ values], cur]
]

(* left op1 middle op2 right: the middle binds as an operand of the level,
	the right too ("Ternary") or one level looser ("TernaryR"); op2's
	result combines the three. *)
opTernary::usage = "opTernary[s, left, opEnd] gives the ternary of the spec s from left, its middle from opEnd on."
opTernary[s_, left_, opEnd_] := ternaryMiddle[s, left, opClimb[First[s], opEnd]]

ternaryMiddle::usage = "ternaryMiddle[s, left, middle] gives the ternary of s from left and its middle, or the middle's failure."
ternaryMiddle[_, _, failure_parseErr] := failure
ternaryMiddle[s_, left_, middle : parseOk[_, after_]] := ternarySecond[s, left, middle, interpret[s[[4]], $opInput, after]]

ternarySecond::usage = "ternarySecond[s, left, middle, second] gives the ternary of s from left, its middle and its second operator, or \
the second operator's failure."
ternarySecond[_, _, _, failure_parseErr] := failure
ternarySecond[s_, left_, parseOk[middle_, _], parseOk[combine_, after_]] := Replace[
	opClimb[If[s[[2]] === "TernaryR", First[s] - 1, First[s]], after],
	parseOk[right_, end_] :> parseOk[combine[left, middle, right], end]
]

(* Lookahead: succeed iff p matches, but reset position. *)
interpretDispatch[ParserCombinator["Lookahead", p_, _], input_, pos_] := Replace[interpret[p, input, pos], _parseOk :> parseOk[Null, pos]]

(* NotFollowedBy: succeed iff p does NOT match. *)
interpretDispatch[ParserCombinator["NotFollowedBy", p_, _], input_, pos_] := Replace[interpret[p, input, pos], {
	_parseOk :> parseErr[pos, "<not followed by parser>", safeChar[input, pos]],
	_ :> parseOk[Null, pos]
}]

(* Try: identical to interpret[p, ...] in the interpretive path -
	there is no committed-input distinction to roll back, since the
	interpretive engine doesn't commit until Sequence has accumulated
	the result. Kept as an explicit combinator so the grammar shape
	stays the same as in a backtracking-by-default parser library, and
	so the FunctionCompile lowering can give it different semantics if
	needed. *)
interpretDispatch[ParserCombinator["Try", p_, _], input_, pos_] :=
	interpret[p, input, pos]

(* The scope: the labels of the ParseScoped parsers being run, innermost
	last. It is dynamic, so a parser that fails or backtracks leaves it as
	it was. *)
$parseScope = {}

interpretDispatch[ParserCombinator["Scoped", {label_, p_}, _], input_, pos_] :=
	Block[{$parseScope = Append[$parseScope, label]}, interpret[p, input, pos]]

interpretDispatch[ParserCombinator["Scope", _, _], _, pos_] :=
	parseOk[$parseScope, pos]

interpretDispatch[ParserCombinator["Condition", {p_, test_}, _], input_, pos_] := Replace[
	interpret[p, input, pos],
	match : parseOk[value_, _] :> If[TrueQ[test[value]], match, parseErr[pos, "<condition>", safeChar[input, pos]]]
]

(* Recursive: look up the held symbol's current value and interpret it.
	When packrat memoisation is on, cache the result by {rule-symbol, pos,
	scope}. *)
interpretDispatch[ParserCombinator["Recursive", Hold[s_Symbol], _], input_, pos_] :=
	If[ $parseMemo === None,
		interpret[s, input, pos],
		With[{key = {Hold[s], pos, $parseScope}},
			If[ KeyExistsQ[$parseMemo, key],
				$parseMemo[key],
				$parseMemo[key] = interpret[s, input, pos]
			]
		]
	]


(* ::Section:: *)
(*GrammarRules lowering*)

(* The built-in GrammarRules is just inert data:
		GrammarRules[{template -> action, template :> action, ...}]
	Each template is a string with optional <name> or <name:Type> slots.
	We split each template into literal segments and slot specs, build a
	ParseSequence of literal-parsers and slot-parsers, then wrap with a
	ParseAction that binds the captured slot values to the slot names in
	the action body. *)

(* Subsidiary-domain definitions (the second arg to GrammarRules).
	A `GrammarToken[name]` whose `name` is a key in this association lowers
	by re-lowering the looked-up form, so any pattern shape lowerPat knows
	(`Alternatives`, `Pattern`, nested `GrammarToken`, ...) is reusable as
	a named domain.  Set per top-level lowering via the Block below; the
	default empty value means the existing slotParser fallback still picks
	up `Word` / `Number` / `Integer` / `Automatic` for the no-defs case. *)
$grammarDefs = <||>

parseGrammarDefs[defs_List] :=
	Association @@ Cases[defs, (Rule | RuleDelayed)[name_String, form_] :> (name -> form)]
parseGrammarDefs[_] := <||>

lowerGrammarRules[HoldPattern[GrammarRules[rules_List]]] :=
	Block[{ps = lowerGrammarRule /@ rules},
		Switch[Length[ps],
			0,
				ParseFail["empty grammar"],
			1,
				First[ps],
			_,
				ParseChoice @@ ps
		]
	]

lowerGrammarRules[HoldPattern[GrammarRules[rules_List, defs_List, ___]]] :=
	Block[{$grammarDefs = parseGrammarDefs[defs]},
		Block[{ps = lowerGrammarRule /@ rules},
			Switch[Length[ps],
				0,
					ParseFail["empty grammar"],
				1,
					First[ps],
				_,
					ParseChoice @@ ps
			]
		]
	]

lowerGrammarRule[(Rule | RuleDelayed)[template_String, body_]] :=
	lowerGrammarRule[template, HoldComplete[body]]

(* second form: take template and held body together.
	With[{...}] is what gives the Function closure access to the local
	slotNames / slotPositions values at parse time (Block-local symbols
	would otherwise be out of scope by then). *)
lowerGrammarRule[template_String, held : HoldComplete[_]] :=
	Block[{segments, slotNames, segParsers, slotPositions},
		segments = parseGrammarTemplate[template];
		slotNames = Cases[segments, grammarSlot[name_, _] :> name];
		segParsers = lowerSegment /@ segments;
		slotPositions = Flatten @ Position[
			segments, grammarSlot[_, _], {1}, Heads -> False
		];
		Switch[Length[segParsers],
			0,
				With[{n = slotNames},
					ParseAction[ParseSucceed[Null], evalBoundBody[held, n, {}] &]
				],
			1,
				If[ slotPositions === {1},
					With[{n = slotNames},
						ParseAction[First[segParsers], evalBoundBody[held, n, {#}] &]
					],
					With[{n = slotNames},
						ParseAction[First[segParsers], evalBoundBody[held, n, {}] &]
					]
				],
			_,
				With[{n = slotNames, p = slotPositions},
					ParseAction[
						ParseSequence @@ segParsers,
						evalBoundBody[held, n, {##}[[p]]] &
					]
				]
		]
	]

(* Splits a template string into a flat list of grammarLit[s] and
	grammarSlot[name, type] segments. The slot syntax accepted is
		<name>           (bare; type Automatic)
		<name:Type>      (e.g. Number, Word, Integer)
	Type is read as a single bareword - more elaborate Restricted[...]
	etc. forms will lower to v0.3+ Interpreter-backed parsers. *)
parseGrammarTemplate::usage = "parseGrammarTemplate[s] gives the segments of the template s, each grammarLit[text] or grammarSlot[name, \
type]."
parseGrammarTemplate[s_String] := Replace[
	DeleteCases[StringSplit[s, RegularExpression["<([A-Za-z][A-Za-z0-9_]*)(?::([^>]+))?>"] :> grammarSlot["$1", "$2"]], ""],
	{text_String :> grammarLit[text], grammarSlot[name_String, ""] :> grammarSlot[name, Automatic]},
	{1}
]

lowerSegment[grammarLit[s_String]] := ParseLiteral[s]
lowerSegment[grammarSlot[_, type_]] := slotParser[type]

(* Default slot parser: a maximal run of word characters, joined. *)
slotParser[Automatic] :=
	ParseAction[ParseSome[ParseCharacter[WordCharacter]], StringJoin]

slotParser["Word"] :=
	ParseAction[ParseSome[ParseCharacter[LetterCharacter]], StringJoin]

slotParser["Number"] :=
	ParseAction[
		ParseSome[ParseCharacter[DigitCharacter]],
		FromDigits @ StringJoin[{##}] &
	]

slotParser["Integer"] := slotParser["Number"]

(* Anything else (semantic types: City, Color, Date, SemanticNumber, ...)
	falls through to Interpreter at parse time.  We consume a word-ish run
	from the current position and feed it to Interpreter[type]; if the
	interpretation fails, the parser fails so the next PEG alternative gets
	a chance.  Multi-word entities (City "New York", DateString "March 5
	2026") need richer slot consumption - the cloud's GrammarRules has
	that ability via private NLP, the local fallback consumes a single
	word run. *)
slotParser[other_String] := interpreterSlot[other]

slotParser[other_] :=
	ParseFail[
		"Slot type " <> ToString[other, InputForm] <> " not supported"
	]

(* private "Interpreter-backed" slot: consume a word-ish run, hand it to
	Interpreter[type], parser-fail if the interpretation fails.
	Implemented as a small ParserCombinator with its own dispatch (the
	ParseAction mechanism cannot fail the parse based on the action's
	return value). *)
interpreterSlot[type_String] := ParserCombinator["InterpreterSlot", type, <||>]

(* Build the binding { slotName -> value, ... } and substitute into the
	held body, then release. Uses ReplaceAll on the bare symbols, scoped
	by the slot name list. *)
evalBoundBody[HoldComplete[body_], slotNames_List, values_List] :=
	ReleaseHold[
		HoldComplete[body] /. Thread[
			(Symbol /@ slotNames) -> values
		]
	]


(* ::Section:: *)
(*GrammarRules: lowering the *pattern* form*)

(* Templates ("the weather in <city>") are handled above. This branch
	handles the richer pattern shapes that real GrammarRules expressions
	carry: FixedOrder, AnyOrder, OptionalElement, DelimitedSequence,
	Repeated (form..), Alternatives (form1 | form2), CaseSensitive,
	GrammarToken["Name"], and the Pattern[name, form] capture form
	(`x : form` syntactic sugar).

	The internal contract: every parser returned by lowerPat emits a
	2-list `{value, bindings}`. `value` is the matched value for the
	parent context to use; `bindings` is an Association of all captured
	{slotName -> capturedValue} that bubble up from Pattern[] inside.
	The top-level rule lowering reads the final bindings and substitutes
	the names into the rule body via the same evalBoundBody machinery
	the template path uses. *)

grammarWs := ParseMany[ParseCharacter[WhitespaceCharacter]]

lowerPat[s_String] := ParseAction[ParseLiteral[s], {#, <||>} &]

(* Verbatim[Pattern] is needed because Pattern[name_, form_] would
	itself be parsed AS a pattern (head Pattern in a pattern context
	names a sub-pattern). Verbatim pins it to the literal head. *)
lowerPat[Verbatim[Pattern][name_, form_]] :=
	With[{nm = SymbolName[Unevaluated[name]], inner = lowerPat[form]},
		ParseAction[
			inner,
			Function[{v, b}, {v, Join[b, <|nm -> v|>]}]
		]
	]

lowerPat[FixedOrder[fs__]] :=
	With[{lowered = lowerPat /@ {fs}},
		ParseAction[
			ParseSequence @@ Riffle[lowered, grammarWs],
			(* args are {v1,b1}, ws1, {v2,b2}, ws2, ..., {vn,bn}; the
				odd indices are the elements, the evens are whitespace *)
			Function[Block[{parts = {##}[[Range[1, Length[{##}], 2]]]},
				{parts[[All, 1]], Join @@ parts[[All, 2]]}
			]]
		]
	]

(* AnyOrder[f1, f2, ...] matches the elements in any permutation.  Lowered
	as a ParseChoice over every permutation of the FixedOrder lowering -
	correct but combinatorial in N (N! alternatives).  Captured bindings
	bubble up by name so `r : "red"` resolves to "red" regardless of which
	slot of the input string carried it; the returned VALUE list is in the
	MATCHED order (`AnyOrder["a","b"]` on "b a" yields {"b","a"}). *)
lowerPat[AnyOrder[fs__]] :=
	With[{lowered = lowerPat /@ {fs}},
		ParseChoice @@ Map[
			perm |-> ParseAction[
				ParseSequence @@ Riffle[perm, grammarWs],
				Function[Block[{parts = {##}[[Range[1, Length[{##}], 2]]]},
					{parts[[All, 1]], Join @@ parts[[All, 2]]}
				]]
			],
			Permutations[lowered]
		]
	]

(* Verbatim[Alternatives] - bare Alternatives in pattern position means
	pattern-OR, which would swallow every call. Pin it to the literal. *)
lowerPat[Verbatim[Alternatives][fs__]] :=
	ParseChoice @@ (lowerPat /@ {fs})

lowerPat[OptionalElement[form_, default_]] :=
	ParseChoice[
		lowerPat[form],
		ParseAction[ParseSucceed[Null], {default, <||>} &]
	]

lowerPat[OptionalElement[form_]] :=
	ParseChoice[
		lowerPat[form],
		ParseAction[ParseSucceed[Null], {Missing["NoMatch"], <||>} &]
	]

(* Verbatim[Repeated] / Verbatim[RepeatedNull] - Repeated[form] is the
	"form.." pattern in WL, similar pinning needed. *)
lowerPat[Verbatim[Repeated][form_]] :=
	ParseAction[
		ParseSome[lowerPat[form]],
		Function[{{##}[[All, 1]], Join @@ {##}[[All, 2]]}]
	]

lowerPat[Verbatim[RepeatedNull][form_]] :=
	ParseAction[
		ParseMany[lowerPat[form]],
		Function[
			If[ Length[{##}] === 0,
				{{}, <||>},
				{{##}[[All, 1]], Join @@ {##}[[All, 2]]}
			]
		]
	]

(* DelimitedSequence[form, sep] - one or more `form`s with `sep`
	between. Sep can be a literal string or an Alternatives of strings,
	so lower it the same way and discard its {v, b} pair. *)
lowerPat[DelimitedSequence[form_, sep_]] :=
	ParseAction[
		ParseSepBy1[lowerPat[form], lowerPat[sep]],
		Function[{{##}[[All, 1]], Join @@ {##}[[All, 2]]}]
	]

(* CaseSensitive[form] - we don't model case insensitivity locally,
	so this is a no-op wrapper. *)
lowerPat[CaseSensitive[form_]] := lowerPat[form]

(* RegularExpression[r] - lower to a ParseRegex primitive that anchors the
	regex to the current position via StringCases[..., StartOfString ~~ ...].
	The matched string is the captured value; no nested bindings. *)
lowerPat[Verbatim[RegularExpression][r_String]] :=
	ParseAction[ParseRegex[r], {#, <||>} &]

(* GrammarToken["Name"] - first look in the subsidiary-domain definitions
	passed as `GrammarRules[rules, defs]`'s second arg; if the name is bound
	there, re-lower the looked-up form so the user's definition behaves
	exactly like an inline pattern.  Otherwise fall back to the built-in
	slot parsers (Word / Number / Integer / Automatic); other types fail
	through slotParser's catchall. *)
lowerPat[GrammarToken[name_String]] := If[
	KeyExistsQ[$grammarDefs, name],
	lowerPat[$grammarDefs[name]],
	ParseAction[slotParser[name], {#, <||>} &]
]

lowerPat[other_] :=
	ParseFail[
		"Pattern element not supported in local GrammarRules lowering: " <>
			ToString[Unevaluated[other], InputForm]
	]

(* Lower a non-template rule. Tried after the template_String branch
	because that one is more specific. *)
lowerGrammarRule[(Rule | RuleDelayed)[pattern_, body_]] :=
	lowerGrammarRulePattern[pattern, HoldComplete[body]]

lowerGrammarRulePattern[pattern_, held : HoldComplete[_]] :=
	With[{p = lowerPat[pattern]},
		ParseAction[
			p,
			(* the action is called with (value, bindings); evaluating the rule
				body needs only the bindings (slot #2), not the matched value *)
			Function[evalBoundBody[held, Keys[#2], Values[#2]]]
		]
	]


(* ::Section:: *)
(*Character-class names for diagnostics*)

charPatName[DigitCharacter] := "<digit>"
charPatName[LetterCharacter] := "<letter>"
charPatName[WhitespaceCharacter] := "<whitespace>"
charPatName[WordCharacter] := "<word character>"
charPatName[HexadecimalCharacter] := "<hex digit>"
charPatName[PunctuationCharacter] := "<punctuation>"
charPatName[HoldPattern[CharacterRange[a_String, b_String]]] := "<" <> a <> "-" <> b <> ">"
(* Verbatim[Alternatives] - a bare Alternatives[...] on a pattern LHS is
	read as the pattern-OR operator (matching ANY arg), which made this
	clause swallow every call and recurse. Verbatim pins it to the literal
	Alternatives head. *)
charPatName[Verbatim[Alternatives][pats__]] :=
	"<" <> StringRiffle[charPatName /@ {pats}, " or "] <> ">"
charPatName[s_String] := s
charPatName[other_] := ToString[other, InputForm]


(* ::Section:: *)
(*ParserCompile : value-threading codegen*)

(* Lowers a ParserCombinator tree to a SINGLE FunctionCompile'd function

		(cgInput :: "String", cgPos :: "MachineInteger") -> {finalPos, value}

	threading the position natively (MachineInteger, the fast lexing path)
	and the *result* as an "InertExpression" built once per matched node
	via KernelFunction callbacks. finalPos = -1 marks failure; on failure
	the shim re-walks the interpreter once to recover the exact ParseError
	(failure is the rare path). Recursion (ParseRecursive) and any node the
	codegen does not handle fall back to the interpreter, as before.

	This replaces the earlier recognition-only codegen (which returned a
	bare position and rebuilt the result interpretively even on success);
	the compiled function now returns the actual result directly. *)

(* kernel-side inert value builders, invoked from compiled code via
	Typed[KernelFunction[..]]. They run in the kernel, so an action f can
	be ANY Wolfram function - hence action-bearing grammars now compile. *)
cgStr = Identity
cgListN = (List[##] &)
cgAppend = Append
cgMissing = (Missing["NoMatch"] &)
cgNull = (Null &)
cgAction = Function[{f, v}, If[ListQ[v], f @@ v, f[v]]]
cgApplyOp = Function[{op, a, b}, op[a, b]]
cgChainRight = Function[{vals, ops},
	Fold[Function[{acc, idx}, ops[[idx]][vals[[idx]], acc]], Last[vals], Reverse[Range[Length[ops]]]]
]

cgInertT = "InertExpression"
cgKF[f_, at_List, ret_] := Typed[KernelFunction[f], at -> ret]
cgNullInert[] := cgKF[cgNull, {}, cgInertT][]

(* held-AST kit: conditions with SameQ and all Set/If/While/CompoundExpr
	must be built held (they would evaluate eagerly against the value-free
	data symbols cgInput/cgPP/cgOK and the fresh cgV/cgI locals). Inert
	value expressions are safe to build eagerly and injected via With. *)
cgIf3[Hold[c_], Hold[t_], Hold[e_]] := Hold[If[c, t, e]]
cgIf2[Hold[c_], Hold[t_]] := Hold[If[c, t]]
cgWhile[Hold[c_], Hold[b_]] := Hold[While[c, b]]
cgSeq[h_Hold] := h
cgSeq[Hold[a___], Hold[b___]] := Hold[a; b]
cgSeq[h1_, h2_, hs__] := cgSeq[cgSeq[h1, h2], hs]
cgSet[sym_, rhs_] := With[{s = sym, r = rhs}, Hold[s = r]]
cgCond[c_] := With[{cc = c}, Hold[cc]]
cgOkk := Hold[cgOK]

cgCtr = 0; cgVsyms = {}; cgIsyms = {}
cgFreshV[] := With[{s = Symbol["Wolfram`Parser`Private`cgV" <> ToString[cgCtr++]]}, AppendTo[cgVsyms, s]; s]
cgFreshI[] := With[{s = Symbol["Wolfram`Parser`Private`cgI" <> ToString[cgCtr++]]}, AppendTo[cgIsyms, s]; s]

(* cgEmit[pc] -> {Hold[statements], valueSym}. Throws cgFail[node] on a
	node the codegen does not handle (e.g. Recursive), or cgInfloop[node]
	for a Many/Some over a nullable parser. *)
cgEmit[other_] := Throw[other, cgFail]

cgEmit[ParserCombinator["Literal", s_String, _]] := With[{v = cgFreshV[], len = StringLength[s], lit = s},
	{cgIf3[
		Hold[cgPP + len - 1 <= StringLength[cgInput] && StringTake[cgInput, {cgPP, cgPP + len - 1}] === lit],
		cgSeq[cgSet[v, cgKF[cgStr, {"String"}, cgInertT][lit]], cgSet[cgPP, cgPP + len]],
		cgSet[cgOK, False]
	], v
	}
]

cgEmit[ParserCombinator["Character", pat_, _]] := With[{v = cgFreshV[]},
	{cgIf3[
		cgCharCond[pat],
		cgSeq[cgSet[v, cgKF[cgStr, {"String"}, cgInertT][StringTake[cgInput, {cgPP, cgPP}]]], cgSet[cgPP, cgPP + 1]],
		cgSet[cgOK, False]
	], v
	}
]

(* native tests (character codes, code ranges) inline to fast code; any
	other class falls back to a KernelFunction wrapping the interpreter's
	own charMatchesQ, so the compiled test matches Parse exactly. Each test
	is built held: evaluated against the value-free cgInput and cgPP, a
	character-code test would fold to a comparison of the character's string
	with a number. A class string patterns name tests its characters below 128
	inline from the class data recorded on Wolfram 15, and asks charMatchesQ of
	any other: DigitCharacter is every decimal digit, not 0 to 9 alone. *)
cgCharCond[pat_] := Replace[cgCharTest[pat], Hold[t_] :> Hold[cgPP <= StringLength[cgInput] && t]]
cgCharTest[pat_] := With[{nt = cgNativeCharTest[pat]},
	If[nt === $cgNoNative,
		With[{k = cgKF[(charMatchesQ[#, pat] &), {"String"}, "Boolean"]}, Hold[k[StringTake[cgInput, {cgPP, cgPP}]]]],
		nt
	]
]
cgNativeCharTest[c_Symbol] /; KeyExistsQ[$cgRecordedClasses, c] && AllTrue[$cgRecordedClasses[c], ListQ[characterClassRuns[#]] &] :=
	(* the code goes to a fresh integer local, not a With: substituted into, a With renames what it
		binds, apart from the tests that name it *)
	With[{v = cgFreshI[]},
		Hold[v = First[ToCharacterCode[StringTake[cgInput, {cgPP, cgPP}]]]; If[v < 128, cgAsciiSlot, cgClassSlot[StringTake[cgInput, {cgPP, cgPP}]]]] /.
			{cgAsciiSlot -> cgAsciiTest[Catenate[characterClassRuns /@ $cgRecordedClasses[c]], v], cgClassSlot -> cgKF[(charMatchesQ[#, c] &), {"String"}, "Boolean"]}
	]
cgNativeCharTest[s_String] /; StringLength[s] === 1 :=
	With[{cc = First @ ToCharacterCode[s]}, Hold[First[ToCharacterCode[StringTake[cgInput, {cgPP, cgPP}]]] == cc]]
cgNativeCharTest[HoldPattern[CharacterRange[a_String, b_String]]] :=
	With[{lo = First @ ToCharacterCode[a], hi = First @ ToCharacterCode[b]},
		Hold[lo <= First[ToCharacterCode[StringTake[cgInput, {cgPP, cgPP}]]] && First[ToCharacterCode[StringTake[cgInput, {cgPP, cgPP}]]] <= hi]
	]
cgNativeCharTest[Verbatim[Alternatives][ps__]] :=
	With[{sub = cgNativeCharTest /@ {ps}}, If[FreeQ[sub, $cgNoNative], Replace[Join @@ sub, Hold[t___] :> Hold[Or[t]]], $cgNoNative]]
cgNativeCharTest[_] := $cgNoNative

(* a class the paclet records, by the names of its classes: its characters below 128 are tested
	inline, as ranges of codes, and any other is asked of charMatchesQ *)
$cgRecordedClasses = <|LetterCharacter -> {"letter"}, DigitCharacter -> {"digit"}, WhitespaceCharacter -> {"whitespace"},
	PunctuationCharacter -> {"punctuation"}, HexadecimalCharacter -> {"hexadecimal"}, WordCharacter -> {"letter", "digit", "number"}
|>
(* the test of the code v, below 128, for the runs: each run's part below 128 a range *)
cgAsciiTest[runs_List, v_Symbol] := With[{ranges = Cases[runs, {lo_Integer, hi_Integer} /; lo <= 127 :> {lo, Min[hi, 127]}]},
	If[ranges === {}, False, Or @@ Map[Function[r, r[[1]] <= v && v <= r[[2]]], ranges]]
]

cgEmit[ParserCombinator["Succeed", val_, _]] := With[{v = cgFreshV[]},
	{cgSet[v, cgKF[(val &), {}, cgInertT][]], v}
]

cgEmit[ParserCombinator["Fail", _, _]] := With[{v = cgFreshV[]},
	{cgSet[cgOK, False], v}
]

cgEmit[ParserCombinator["Sequence", pcs_List, _]] := Module[{parts = cgEmit /@ pcs, vs, v = cgFreshV[], n = Length[pcs]},
	vs = parts[[All, 2]];
	{cgSeq[
		Fold[Function[{acc, part}, cgSeq[acc, cgIf2[cgOkk, part[[1]]]]],
			First[parts][[1]], Rest[parts]
		],
		cgIf2[cgOkk, cgSet[v, cgKF[cgListN, ConstantArray[cgInertT, n], cgInertT] @@ vs]]
	], v
	}
]

cgEmit[ParserCombinator["Choice", pcs_List, _]] := Module[{parts = cgEmit /@ pcs, v = cgFreshV[], st = cgFreshI[]},
	{cgSeq[
		cgSet[st, cgPP],
		Fold[
			Function[{elseAcc, part},
				cgSeq[cgSet[cgOK, True], cgSet[cgPP, st], part[[1]],
					cgIf3[cgOkk, cgSet[v, part[[2]]], elseAcc]
				]
			],
			cgSet[cgOK, False],
			Reverse[parts]
		]
	], v
	}
]

cgEmit[ParserCombinator["ChoiceLongest", pcs_List, _]] := Module[
	{parts = cgEmit /@ pcs, v = cgFreshV[], st = cgFreshI[], best = cgFreshI[], any = cgFreshI[]},
	{cgSeq[
		cgSet[st, cgPP], cgSet[best, -1], cgSet[any, 0],
		cgSeq @@ Map[
			Function[part,
				cgSeq[cgSet[cgPP, st], cgSet[cgOK, True], part[[1]],
					cgIf2[cgCond[cgOK && cgPP > best],
						cgSeq[cgSet[best, cgPP], cgSet[v, part[[2]]], cgSet[any, 1]]
					]
				]
			],
			parts
		],
		cgIf3[cgCond[any > 0],
			cgSeq[cgSet[cgOK, True], cgSet[cgPP, best]],
			cgSet[cgOK, False]
		]
	], v
	}
]

cgEmit[ParserCombinator["Optional", p_, _]] := Module[{part = cgEmit[p], v = cgFreshV[], st = cgFreshI[]},
	{cgSeq[cgSet[st, cgPP], part[[1]],
		cgIf3[cgOkk, cgSet[v, part[[2]]],
			cgSeq[cgSet[cgOK, True], cgSet[cgPP, st], cgSet[v, cgKF[cgMissing, {}, cgInertT][]]]
		]
	], v
	}
]

cgEmit[ParserCombinator["Many", p_, _]] := (cgInfloopCheck["Many", p];
	Module[{part = cgEmit[p], v = cgFreshV[], st = cgFreshI[], loop = cgFreshI[]},
	{cgSeq[
		cgSet[v, cgKF[cgListN, {}, cgInertT][]],
		cgSet[loop, 1],
		cgWhile[cgCond[loop > 0],
			cgSeq[cgSet[st, cgPP], cgSet[cgOK, True], part[[1]],
				cgIf3[cgCond[cgOK && cgPP > st],
					cgSet[v, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][v, part[[2]]]],
					cgSeq[cgSet[cgOK, True], cgSet[cgPP, st], cgSet[loop, 0]]
				]
			]
		]
	], v
	}
	]
)

cgEmit[ParserCombinator["Some", p_, _]] := (cgInfloopCheck["Some", p];
	Module[{part = cgEmit[p], v = cgFreshV[], st = cgFreshI[], loop = cgFreshI[], cnt = cgFreshI[]},
	{cgSeq[
		cgSet[v, cgKF[cgListN, {}, cgInertT][]],
		cgSet[loop, 1], cgSet[cnt, 0],
		cgWhile[cgCond[loop > 0],
			cgSeq[cgSet[st, cgPP], cgSet[cgOK, True], part[[1]],
				cgIf3[cgCond[cgOK && cgPP > st],
					cgSeq[cgSet[v, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][v, part[[2]]]], cgSet[cnt, cnt + 1]],
					cgSeq[cgSet[cgOK, True], cgSet[cgPP, st], cgSet[loop, 0]]
				]
			]
		],
		cgSet[cgOK, cnt > 0]
	], v
	}
	]
)

cgEmit[ParserCombinator["Between", {o_, p_, c_}, _]] := Module[{po = cgEmit[o], pm = cgEmit[p], pc2 = cgEmit[c], v = cgFreshV[]},
	{cgSeq[po[[1]], cgIf2[cgOkk, pm[[1]]], cgIf2[cgOkk, pc2[[1]]],
		cgIf2[cgOkk, cgSet[v, pm[[2]]]]
	], v
	}
]

cgEmit[ParserCombinator["Action", {p_, f_}, _]] := Module[{part = cgEmit[p], v = cgFreshV[]},
	{cgSeq[part[[1]],
		cgIf2[cgOkk, cgSet[v, cgKF[cgAction, {cgInertT, cgInertT}, cgInertT][cgKF[(f &), {}, cgInertT][], part[[2]]]]]
	], v
	}
]

cgEmit[ParserCombinator["Lookahead", p_, _]] := Module[{part = cgEmit[p], v = cgFreshV[], st = cgFreshI[]},
	{cgSeq[cgSet[st, cgPP], part[[1]],
		cgIf2[cgOkk, cgSeq[cgSet[cgPP, st], cgSet[v, cgKF[cgNull, {}, cgInertT][]]]]
	], v
	}
]

cgEmit[ParserCombinator["NotFollowedBy", p_, _]] := Module[{part = cgEmit[p], v = cgFreshV[], st = cgFreshI[]},
	{cgSeq[cgSet[st, cgPP], part[[1]], cgSet[cgPP, st],
		cgIf3[cgOkk, cgSet[cgOK, False], cgSeq[cgSet[cgOK, True], cgSet[v, cgKF[cgNull, {}, cgInertT][]]]]
	], v
	}
]

cgEmit[ParserCombinator["Try", p_, _]] := cgEmit[p]

(* sepBy / sepBy1 - result is the list of p-results; a trailing separator
	is not consumed (rolled back to the last fully-matched p). *)
cgSepLoop[firstPart_, sepPart_, loopPart_, v_, cur_, loop_] :=
	cgSeq[
		cgSet[v, cgKF[cgListN, {}, cgInertT][]],
		cgSet[v, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][v, firstPart[[2]]]],
		cgSet[cur, cgPP], cgSet[loop, 1],
		cgWhile[cgCond[loop > 0],
			cgSeq[cgSet[cgPP, cur], cgSet[cgOK, True], sepPart[[1]],
				cgIf3[cgOkk,
					cgSeq[loopPart[[1]],
						cgIf3[cgCond[cgOK && cgPP > cur],
							cgSeq[cgSet[v, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][v, loopPart[[2]]]], cgSet[cur, cgPP]],
							cgSet[loop, 0]
						]
					],
					cgSet[loop, 0]
				]
			]
		],
		cgSet[cgOK, True], cgSet[cgPP, cur]
	]

cgEmit[ParserCombinator["SepBy", {p_, sep_}, _]] := Module[
	{fp = cgEmit[p], sp = cgEmit[sep], lp = cgEmit[p], v = cgFreshV[], st = cgFreshI[], cur = cgFreshI[], loop = cgFreshI[]},
	{cgSeq[
		cgSet[st, cgPP], cgSet[cgOK, True], fp[[1]],
		cgIf3[cgOkk,
			cgSepLoop[fp, sp, lp, v, cur, loop],
			cgSeq[cgSet[cgOK, True], cgSet[cgPP, st], cgSet[v, cgKF[cgListN, {}, cgInertT][]]]
		]
	], v
	}
]

cgEmit[ParserCombinator["SepBy1", {p_, sep_}, _]] := Module[
	{fp = cgEmit[p], sp = cgEmit[sep], lp = cgEmit[p], v = cgFreshV[], cur = cgFreshI[], loop = cgFreshI[]},
	{cgSeq[
		cgSet[cgOK, True], fp[[1]],
		cgIf2[cgOkk, cgSepLoop[fp, sp, lp, v, cur, loop]]
	], v
	}
]

cgEmit[ParserCombinator["ChainLeft", {p_, op_}, _]] := Module[
	{fp = cgEmit[p], opp = cgEmit[op], np = cgEmit[p], v = cgFreshV[], cur = cgFreshI[], loop = cgFreshI[]},
	{cgSeq[
		cgSet[cgOK, True], fp[[1]],
		cgIf2[cgOkk,
			cgSeq[cgSet[v, fp[[2]]], cgSet[cur, cgPP], cgSet[loop, 1],
				cgWhile[cgCond[loop > 0],
					cgSeq[cgSet[cgPP, cur], cgSet[cgOK, True], opp[[1]],
						cgIf3[cgOkk,
							cgSeq[np[[1]],
								cgIf3[cgOkk,
									cgSeq[cgSet[v, cgKF[cgApplyOp, {cgInertT, cgInertT, cgInertT}, cgInertT][opp[[2]], v, np[[2]]]], cgSet[cur, cgPP]],
									cgSet[loop, 0]
								]
							],
							cgSet[loop, 0]
						]
					]
				],
				cgSet[cgOK, True], cgSet[cgPP, cur]
			]
		]
	], v
	}
]

cgEmit[ParserCombinator["ChainRight", {p_, op_}, _]] := Module[
	{fp = cgEmit[p], opp = cgEmit[op], np = cgEmit[p], v = cgFreshV[], vals = cgFreshV[], ops = cgFreshV[], cur = cgFreshI[], loop = cgFreshI[]},
	{cgSeq[
		cgSet[cgOK, True], fp[[1]],
		cgIf2[cgOkk,
			cgSeq[
				cgSet[vals, cgKF[cgListN, {}, cgInertT][]], cgSet[ops, cgKF[cgListN, {}, cgInertT][]],
				cgSet[vals, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][vals, fp[[2]]]],
				cgSet[cur, cgPP], cgSet[loop, 1],
				cgWhile[cgCond[loop > 0],
					cgSeq[cgSet[cgPP, cur], cgSet[cgOK, True], opp[[1]],
						cgIf3[cgOkk,
							cgSeq[np[[1]],
								cgIf3[cgCond[cgOK && cgPP > cur],
									cgSeq[
										cgSet[ops, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][ops, opp[[2]]]],
										cgSet[vals, cgKF[cgAppend, {cgInertT, cgInertT}, cgInertT][vals, np[[2]]]],
										cgSet[cur, cgPP]
									],
									cgSet[loop, 0]
								]
							],
							cgSet[loop, 0]
						]
					]
				],
				cgSet[v, cgKF[cgChainRight, {cgInertT, cgInertT}, cgInertT][vals, ops]],
				cgSet[cgOK, True], cgSet[cgPP, cur]
			]
		]
	], v
	}
]

(* nullable check for infloop diagnosis *)
cgNullableQ[ParserCombinator["Succeed", _, _]] := True
cgNullableQ[ParserCombinator["Fail", _, _]] := False
cgNullableQ[ParserCombinator["Literal", s_String, _]] := s === ""
cgNullableQ[ParserCombinator["Character", _, _]] := False
cgNullableQ[ParserCombinator["Optional" | "Many" | "Lookahead" | "NotFollowedBy" | "SepBy", _, _]] := True
cgNullableQ[ParserCombinator["Some" | "Try" | "Action" | "SepBy1" | "ChainLeft" | "ChainRight", {p_, ___}, _]] := cgNullableQ[p]
cgNullableQ[ParserCombinator["Some" | "Try" | "Action", p : ParserCombinator[__], _]] := cgNullableQ[p]
cgNullableQ[ParserCombinator["Sequence", pcs_List, _]] := AllTrue[pcs, cgNullableQ]
cgNullableQ[ParserCombinator["Choice" | "ChoiceLongest", pcs_List, _]] := AnyTrue[pcs, cgNullableQ]
cgNullableQ[ParserCombinator["Between", {o_, p_, c_}, _]] := AllTrue[{o, p, c}, cgNullableQ]
cgNullableQ[_] := False

cgInfloopCheck[which_, p_] := If[cgNullableQ[p], Throw[ParserCombinator[which, p, <||>], cgInfloop]]

(* driver: assemble the held Function and feed to FunctionCompile *)
(* Build Hold[{cgPP=cgPos, cgOK=True, v=ni..., i=0...}] in one O(n) pass.
	(A per-symbol ReplaceAll into a growing Vars[...] is O(n^2) and chokes
	on large grammars - the inlined non-terminal bodies run to tens of
	thousands of locals.) *)
cgMkVarBlock[vsyms_List, isyms_List] := With[{ni = cgNullInert[]},
	Module[{vh, ih, allh},
		vh = (With[{s = #}, Hold[s = ni]] &) /@ vsyms;
		ih = (With[{s = #}, Hold[s = 0]] &) /@ isyms;
		allh = Join[{Hold[cgPP = cgPos], Hold[cgOK = True]}, vh, ih];
		Replace[Flatten[Hold @@ allh, 1, Hold], Hold[xs___] :> Hold[{xs}]]
	]
]

cgMkModule[Hold[vars_], Hold[body_]] := Hold[Module[vars, body]]
(* cgInput/cgPos are the compiled function's ABI: the (opaque) module body `mb`
	reads them at runtime, so CodeInspector can't see the use and flags them. *)
(* :!CodeAnalysis::BeginBlock:: *)
(* :!CodeAnalysis::Disable::UnusedParameter:: *)
cgMkFunction[Hold[mb_]] := Hold[Function[{Typed[cgInput, "String"], Typed[cgPos, "MachineInteger"]}, mb]]
(* :!CodeAnalysis::EndBlock:: *)

(* Quiet wraps the whole assembly: building char-class tests and length
	guards evaluates StringTake/StringLength/DigitQ/CharacterRange over the
	value-free codegen symbols cgInput/cgPP, which emit harmless ::strse /
	::string / ::argtype messages. No user code runs here (actions are
	wrapped in KernelFunction, not executed), so suppressing is safe. *)
cgAssemble[pc_] := Quiet @ Module[{er, stmts, rootV, bodyHold, retH, varBlk},
	cgCtr = 0; cgVsyms = {}; cgIsyms = {};
	er = cgEmit[pc];
	stmts = er[[1]]; rootV = er[[2]];
	retH = With[{rv = rootV, ni = cgNullInert[]}, Hold[If[cgOK, {cgPP, rv}, {-1, ni}]]];
	bodyHold = cgSeq[stmts, retH];
	varBlk = cgMkVarBlock[cgVsyms, cgIsyms];
	ReleaseHold[cgMkFunction[cgMkModule[varBlk, bodyHold]]]
]

(* shim bridging the compiled {finalPos, value} to the parseOk/parseErr
	internal contract that interpretDispatch's "Code" path expects. The
	stripped tree is baked into the closure so the failure re-walk works
	even after the compiled parser is serialized and reloaded in a fresh
	kernel; if that re-walk can't run (e.g. a recursive grammar whose
	ParseRecursive symbol bindings are absent after reload) it degrades to
	a generic-but-valid ParseError rather than leaking a malformed result. *)
cgShim[pc_, cf_CompiledCodeFunction] :=
	With[{stripped = ParserCombinator[pc[[1]], pc[[2]], KeyDrop[pc[[3]], "Code"]],
			recursiveQ = ! FreeQ[pc, ParserCombinator["Recursive", _, _]]
	},
		Function[{input, pos},
			Module[{r = cf[input, pos]},
				Which[
					r[[1]] >= 0, parseOk[r[[2]], r[[1]]],
					(* non-recursive: a clean interpreter re-walk recovers
						the exact ParseError (works in-session and after
						serialization - the stripped tree is self-contained). *)
					! recursiveQ, interpret[stripped, input, pos],
					(* recursive: the re-walk would need ParseRecursive
						symbol bindings that may be gone after a reload, so
						report a self-contained generic failure instead. *)
					True, parseErr[pos, "<parse failed>", safeChar[input, pos]]
				]
			]
		]
	]

(* ::Section:: *)
(*Recursive grammars*)

(* A grammar that uses ParseRecursive can't be lowered to a single flat
	function. Instead each non-terminal becomes a typed FunctionDeclaration
	returning an inert parse-state cgOkState[value, newPos] / cgFailState,
	and a ParseRecursive[s] reference compiles to a call to that
	declaration; the whole set goes through FunctionCompile together via
	mutual recursion. The root function still returns the {finalPos, value}
	tuple the shim expects.

	NOTE: this path is correct but the Wolfram Compiler is slow on it -
	even a one-non-terminal grammar takes tens of seconds, and a grammar
	whose non-recursive references inline into one huge function (LaTeX)
	can exceed any practical budget. It is therefore invoked only on
	explicit "Recursive" -> True, and the result is meant to be compiled
	once and serialized (Export/Import of the returned ParserCombinator). *)

cgMkOk = Function[{v, p}, cgOkState[v, p]]
cgMkFail = (cgFailState &)
cgPosOf = Function[st, If[MatchQ[st, _cgOkState], st[[2]], -1]]
cgValOf = Function[st, If[MatchQ[st, _cgOkState], st[[1]], Null]]

cgEmit[ParserCombinator["Recursive", h : Hold[_Symbol], _]] :=
	If[KeyExistsQ[cgNtNameMap, h],
		With[{v = cgFreshV[], stTmp = cgFreshV[], fn = cgNtNameMap[h]},
			{cgSeq[
				cgSet[stTmp, fn[cgInput, cgPP]],
				cgSet[cgPP, cgKF[cgPosOf, {cgInertT}, "MachineInteger"][stTmp]],
				cgSet[cgOK, cgPP >= 0],
				cgSet[v, cgKF[cgValOf, {cgInertT}, cgInertT][stTmp]]
			], v
			}
		],
		Throw[ParserCombinator["Recursive", h, <||>], cgFail]
	]
cgNtNameMap = <||>

(* collect all Hold[sym] reachable through Recursive nodes *)
cgCollectNts::usage = "cgCollectNts[root] gives the Hold[symbol] of each non-terminal the parser root reaches through Recursive \
nodes, in the order a breadth-first walk meets them."
cgCollectNts[rootPc_] := First @ NestWhile[ntVisit, {{}, recursiveHolds[rootPc]}, Last[#] =!= {} &]

recursiveHolds::usage = "recursiveHolds[x] gives the Hold[symbol] of each Recursive node in x."
recursiveHolds[x_] := Cases[x, ParserCombinator["Recursive", held_Hold, _] :> held, Infinity]

ntVisit::usage = "ntVisit[{seen, queue}] gives the walk's state after the first of the queue: met, and the non-terminals it reaches \
queued, where it was not met before."
ntVisit[{seen_List, {current_, rest___}}] /; MemberQ[seen, current] := {seen, {rest}}
ntVisit[{seen_List, {current_, rest___}}] := {Append[seen, current], Join[{rest}, recursiveHolds[ReleaseHold[current]]]}

(* one function body; asTuple=True for the root (returns {finalPos,value}),
	False for a non-terminal (returns inert state). Snapshots the fresh-var
	lists so each compiled function gets its own locals. *)
cgEmitFnBody[pc_, asTuple_] := Module[{v0 = Length[cgVsyms], i0 = Length[cgIsyms], er, stmts, rootV, retH, varBlk},
	er = cgEmit[pc];
	stmts = er[[1]]; rootV = er[[2]];
	retH = If[asTuple,
		With[{rv = rootV, ni = cgNullInert[]}, Hold[If[cgOK, {cgPP, rv}, {-1, ni}]]],
		With[{rv = rootV, mkOk = cgKF[cgMkOk, {cgInertT, "MachineInteger"}, cgInertT],
				mkFail = cgKF[cgMkFail, {}, cgInertT]
		},
			Hold[If[cgOK, mkOk[rv, cgPP], mkFail[]]]
		]
	];
	varBlk = cgMkVarBlock[cgVsyms[[v0 + 1 ;;]], cgIsyms[[i0 + 1 ;;]]];
	cgMkModule[varBlk, cgSeq[stmts, retH]]
]

(* cgInput/cgPos are the compiled function's ABI (read by the opaque body mb). *)
(* :!CodeAnalysis::BeginBlock:: *)
(* :!CodeAnalysis::Disable::UnusedParameter:: *)
cgMkDecl[Hold[fnsym_], Hold[mb_]] :=
	Hold[FunctionDeclaration[fnsym, Typed[{"String", "MachineInteger"} -> "InertExpression"]@
		Function[{Typed[cgInput, "String"], Typed[cgPos, "MachineInteger"]}, mb]
	]]
(* :!CodeAnalysis::EndBlock:: *)

cgJoinDecls[declHolds_List, Hold[rootFn_]] :=
	With[{dd = declHolds /. Hold[d_] :> d, rf = rootFn}, Hold[{dd, rf}]]

cgAssembleRec[rootPc_] := Quiet @ Module[{nts, declHolds, rootFnHold},
	cgCtr = 0; cgVsyms = {}; cgIsyms = {};
	nts = cgCollectNts[rootPc];
	cgNtNameMap = Association @ MapIndexed[
		#1 -> Symbol["Wolfram`Parser`Private`cgNT" <> ToString[#2[[1]]]] &, nts
	];
	declHolds = (With[{fnsym = cgNtNameMap[#], body = cgEmitFnBody[ReleaseHold[#], False]},
		cgMkDecl[Hold[fnsym], body]
	] &
	) /@ nts;
	rootFnHold = cgMkFunction[cgEmitFnBody[rootPc, True]];
	ReleaseHold[cgJoinDecls[declHolds, rootFnHold]]
]


(* ============================================================
	PEG-VM backend ("Method" -> "PEGVM")
	------------------------------------------------------------
	The Wolfram Compiler is too slow to FunctionCompile a large
	recursive grammar (LaTeX is one ~24k-node function) and old Compile
	cannot compile recursion natively. The PEG-VM sidesteps both: a single
	LPEG-style parsing machine is compiled ONCE (native, recursion via an
	explicit stack), and each grammar is lowered to an integer instruction
	table - DATA, not code - so any grammar of any size "compiles" in plain
	WL in milliseconds-to-seconds and runs on the one native VM. Captures
	record (nodeId, position) events during the native run; a WL post-pass
	rebuilds the exact result (same actions as the interpreter).

	Opcodes (3 ints/instruction, ip steps by 3):
	1 Char a | 2 Any | 3 Range a b | 17 Set a(classRow)  - terminals
	4 Jump | 5 Choice | 6 Call | 7 Return | 8 Commit
	13 PartialCommit | 14 BackCommit | 15 FailTwice | 9 Fail | 10 End
	18 OpenCap a(nodeId) | 19 CloseCap
	============================================================ *)

(* the VM, compiled once and memoised on first use *)
pegMachine := pegMachine = Compile[
	{{prog, _Integer, 1}, {codes, _Integer, 1}, {classes, _Integer, 2},
	{start, _Integer}, {stackMax, _Integer}, {capMax, _Integer}, {maxSteps, _Integer}
	},
	Module[{ip = 1, sp = start, n = Length[codes], top = 0, op, a, fail, result = -1, halt = 0, c, steps = 0,
			stkIp = Table[0, {stackMax}], stkSp = Table[0, {stackMax}], stkCap = Table[0, {stackMax}],
			capTop = 0, capTag = Table[0, {capMax}], capSp = Table[0, {capMax}],
			csTop = 0, csStk = Table[0, {stackMax}], stkCs = Table[0, {stackMax}],   (* capTop save-stack (sep captures) + its backtrack record *)
			lgTop = 0, lgSp = Table[0, {stackMax}], lgBest = Table[0, {stackMax}],
			lgAlt = Table[0, {stackMax}], lgCap = Table[0, {stackMax}],
			cw = Length[classes[[1]]]
	},   (* char-class table width (>=128; wider when the input has non-ASCII codes remapped in) *)
		(* maxSteps bounds total work: without packrat memoisation a PEG can
			backtrack super-linearly on adversarial input, and a native loop
			is not TimeConstrained-interruptible, so we abort to a failure
			(result stays -1) - matching the interpreter's bounded behaviour. *)
		While[halt == 0,
			steps++;
			(* bail on a runaway: too many steps (catastrophic backtracking)
				or the frame stack nearing its bound (deep nesting). Both
				abort to a failure, like the interpreter's depth guard, so a
				native loop can't run away / overflow its arrays. *)
			If[steps > maxSteps || top >= stackMax - 16, halt = 1; result = -1,
			op = prog[[ip]]; a = prog[[ip + 1]]; fail = 0;
			Which[
				(* longest-match (ChoiceLongest): 20 LStart, 21 LMeasure altIdx,
					22 LDispatch nAlts (followed by an inline address table).
					capTop is saved/restored because measurement re-enters
					capture-emitting non-terminal blocks via Call. *)
				op == 20, lgTop++; lgSp[[lgTop]] = sp; lgCap[[lgTop]] = capTop; lgBest[[lgTop]] = -1; lgAlt[[lgTop]] = -1; ip += 3,
				op == 21, If[sp > lgBest[[lgTop]], lgBest[[lgTop]] = sp; lgAlt[[lgTop]] = a]; sp = lgSp[[lgTop]]; capTop = lgCap[[lgTop]]; ip += 3,
				op == 22, If[lgBest[[lgTop]] < 0, lgTop--; fail = 1, sp = lgSp[[lgTop]]; capTop = lgCap[[lgTop]]; ip = prog[[ip + 3 + 3*lgAlt[[lgTop]] + 1]]; lgTop--],
				op == 1, If[sp <= n && codes[[sp]] == a, sp++; ip += 3, fail = 1],
				op == 3, If[sp <= n && a <= codes[[sp]] <= prog[[ip + 2]], sp++; ip += 3, fail = 1],
				op == 2, If[sp <= n, sp++; ip += 3, fail = 1],
				op == 17, If[sp <= n && (c = codes[[sp]]) <= cw && classes[[a, c]] == 1, sp++; ip += 3, fail = 1],
				op == 4, ip = a,
				op == 5, top++; stkIp[[top]] = a; stkSp[[top]] = sp; stkCap[[top]] = capTop; stkCs[[top]] = csTop; ip += 3,
				op == 6, top++; stkIp[[top]] = ip + 3; stkSp[[top]] = -1; stkCap[[top]] = capTop; stkCs[[top]] = csTop; ip = a,
				op == 7, ip = stkIp[[top]]; top--,
				op == 8, top--; ip = a,
				(* PartialCommit with a progress guard: if the loop body
					advanced, update the frame and iterate; if it matched
					without consuming (nullable body), discard its captures
					and exit the loop instead of spinning forever. *)
				op == 13, If[sp > stkSp[[top]],
					stkSp[[top]] = sp; stkCap[[top]] = capTop; stkCs[[top]] = csTop; ip = a,
					capTop = stkCap[[top]]; csTop = stkCs[[top]]; top--; ip += 3
				],
				op == 14, sp = stkSp[[top]]; capTop = stkCap[[top]]; csTop = stkCs[[top]]; top--; ip = a,
				op == 15, top--; fail = 1,
				op == 18, capTop++; capTag[[capTop]] = a; capSp[[capTop]] = sp; ip += 3,
				op == 19, capTop++; capTag[[capTop]] = 0; capSp[[capTop]] = sp; ip += 3,
				op == 23, csTop++; csStk[[csTop]] = capTop; ip += 3,   (* CapPush: save capTop *)
				op == 24, capTop = csStk[[csTop]]; csTop--; ip += 3,    (* CapPop: discard captures since the CapPush *)
				op == 9, fail = 1,
				op == 10, result = sp; halt = 1,
				True, halt = 1
			];
			If[fail == 1,
				While[top > 0 && stkSp[[top]] == -1, top--];
				If[top == 0, result = -1; halt = 1,
					sp = stkSp[[top]]; ip = stkIp[[top]]; capTop = stkCap[[top]]; csTop = stkCs[[top]]; top--
				]
			]
			]   (* close If[steps > maxSteps, abort, dispatch] *)
		];
		Join[{result, capTop}, Take[capTag, capTop], Take[capSp, capTop]]
	]
]

(* lower for the PEG backend: keep Action/derived; ChoiceLongest -> Choice *)
pegLower[ParserCombinator[t : ("Sequence" | "Choice" | "ChoiceLongest"), ps_List, o_]] := ParserCombinator[t, pegLower /@ ps, o]
pegLower[ParserCombinator["Action", {p_, f_}, o_]] := ParserCombinator["Action", {pegLower[p], f}, o]
pegLower[ParserCombinator[t : ("Many" | "Some" | "Optional" | "Lookahead" | "NotFollowedBy" | "Try"), p_ParserCombinator, o_]] := ParserCombinator[t, pegLower[p], o]
pegLower[ParserCombinator[t : ("SepBy" | "SepBy1" | "ChainLeft" | "ChainRight"), {p_, q_}, o_]] := ParserCombinator[t, {pegLower[p], pegLower[q]}, o]
pegLower[ParserCombinator["Between", {a_, b_, c_}, o_]] := ParserCombinator["Between", {pegLower[a], pegLower[b], pegLower[c]}, o]
pegLower[other_] := other

(* lower a grammar to <|"Prog","Classes","Spec"|>; throws pegFail on a
	node the backend doesn't handle. Recognition-only sub-emit (eRec) is
	used for separators so they don't pollute the capture tree. *)
pegCompile[root_] := Module[
	{lblCtr = 0, nodeCtr = 0, ntLbl = <||>, ntQueue = {}, classMap = <||>, classRows = {}, classPats = {}, specTable = <||>,
	fresh, classIdx, getNtLbl, reg, eNode, eRaw, eRec, eRawChoiceTail, instrs, rootLbl, blocks, h
	},
	fresh[] := (++lblCtr);
	(* a class is an ASCII (1..128) membership row; the pattern itself is
		kept too so non-ASCII input codes can be classified at parse time. *)
	classIdx[pat_] := Lookup[classMap, Key[pat], (
		AppendTo[classRows, Boole[charMatchesQ[FromCharacterCode[#], pat]] & /@ Range[128]];
		AppendTo[classPats, pat];
		classMap[pat] = Length[classRows]
	)];
	getNtLbl[hh_Hold] := If[KeyExistsQ[ntLbl, hh], ntLbl[hh],
		With[{lb = fresh[]}, ntLbl[hh] = lb; AppendTo[ntQueue, hh]; lb]
	];
	(* store a COMPACT per-node record: rebuild only needs the type, plus
		the action function / literal string / succeed value. Keeping the
		whole ParserCombinator (with its child subtrees) per node blows the
		serialized size up by orders of magnitude. *)
	reg[pc_] := (++nodeCtr; specTable[nodeCtr] = Switch[pc[[1]],
		"Literal",
			{"Literal", pc[[2]]},
		"Action",
			{"Action", pc[[2, 2]]},
		"Succeed",
			{"Succeed", pc[[2]]},
		_,
			{pc[[1]]}
	]; nodeCtr
	);

	(* longest-match: measure each alt with eRec, remember the furthest, then
		re-run only that alt with commitEmit (eNode carries its captures). *)
	emitLongest[ps_, commitEmit_] := Module[{k = Length[ps], marks, clbls, lend = fresh[], meas, tbl, blks},
		marks = Table[fresh[], {k + 1}]; clbls = Table[fresh[], {k}];
		meas = Join @@ Table[With[{mi = fresh[]},
			Join[{Mark[marks[[i]]], {5, Lbl[marks[[i + 1]]], 0}}, eRec[ps[[i]]],
				{{8, Lbl[mi], 0}, Mark[mi], {21, i - 1, 0}}
			]
		], {i, k}
		];
		tbl = Table[{0, Lbl[clbls[[j]]], 0}, {j, k}];
		blks = Join @@ Table[Join[{Mark[clbls[[j]]]}, commitEmit[ps[[j]]], {{4, Lbl[lend], 0}}], {j, k}];
		Join[{{20, 0, 0}}, meas, {Mark[marks[[k + 1]]], {22, k, 0}}, tbl, blks, {Mark[lend]}]
	];

	eRec[ParserCombinator["Literal", s_, _]] := ({1, #, 0} & /@ ToCharacterCode[s]);
	eRec[ParserCombinator["Character", pat_, _]] := {{17, classIdx[pat], 0}};
	eRec[ParserCombinator["Succeed", _, _]] := {}; eRec[ParserCombinator["Fail", _, _]] := {{9, 0, 0}};
	eRec[ParserCombinator["Sequence", ps_, _]] := Join @@ (eRec /@ ps);
	eRec[ParserCombinator["Choice", {p_}, _]] := eRec[p];
	eRec[ParserCombinator["Choice", ps_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[a], 0}}, eRec[First[ps]], {{8, Lbl[b], 0}, Mark[a]}, eRec[ParserCombinator["Choice", Rest[ps], <||>]], {Mark[b]}]
	];
	eRec[ParserCombinator["Many", p_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[b], 0}, Mark[a]}, eRec[p], {{13, Lbl[a], 0}, Mark[b]}]
	];
	eRec[ParserCombinator["Some", p_, _]] := Join[eRec[p], eRec[ParserCombinator["Many", p, <||>]]];
	eRec[ParserCombinator["Optional", p_, _]] := Module[{a = fresh[]}, Join[{{5, Lbl[a], 0}}, eRec[p], {{8, Lbl[a], 0}, Mark[a]}]];
	eRec[ParserCombinator["Between", {o_, p_, c_}, _]] := Join[eRec[o], eRec[p], eRec[c]];
	eRec[ParserCombinator["Recursive", hh_Hold, _]] := {{6, Lbl[getNtLbl[hh]], 0}};
	eRec[ParserCombinator["Lookahead", p_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[a], 0}}, eRec[p], {{14, Lbl[b], 0}, Mark[a], {9, 0, 0}, Mark[b]}]
	];
	eRec[ParserCombinator["NotFollowedBy", p_, _]] := Module[{a = fresh[]}, Join[{{5, Lbl[a], 0}}, eRec[p], {{15, 0, 0}, Mark[a]}]];
	eRec[ParserCombinator["Action", {p_, _}, _]] := eRec[p];
	eRec[ParserCombinator["Try", p_, _]] := eRec[p];
	eRec[ParserCombinator[t : ("SepBy" | "SepBy1"), {p_, sep_}, _]] := Module[{a = fresh[], b = fresh[], c = fresh[]},
		With[{core = Join[eRec[p], {{5, Lbl[b], 0}, Mark[a]}, eRec[sep], eRec[p], {{13, Lbl[a], 0}, Mark[b]}]},
			If[t === "SepBy", Join[{{5, Lbl[c], 0}}, core, {{8, Lbl[c], 0}, Mark[c]}], core]
		]
	];
	eRec[ParserCombinator[("ChainLeft" | "ChainRight"), {p_, op_}, _]] := eRec[ParserCombinator["Sequence", {p, ParserCombinator["Many", ParserCombinator["Sequence", {op, p}, <||>], <||>]}, <||>]];
	eRec[ParserCombinator["ChoiceLongest", ps_, _]] := emitLongest[ps, eRec];
	eRec[other_] := Throw[other, pegFail];

	eNode[r : ParserCombinator["Recursive", _, _]] := eRaw[r];
	eNode[pc_] := With[{id = reg[pc]}, Join[{{18, id, 0}}, eRaw[pc], {{19, 0, 0}}]];

	eRaw[ParserCombinator["Literal", s_, _]] := ({1, #, 0} & /@ ToCharacterCode[s]);
	eRaw[ParserCombinator["Character", pat_, _]] := {{17, classIdx[pat], 0}};
	eRaw[ParserCombinator["Succeed", _, _]] := {}; eRaw[ParserCombinator["Fail", _, _]] := {{9, 0, 0}};
	eRaw[ParserCombinator["Sequence", ps_, _]] := Join @@ (eNode /@ ps);
	eRaw[ParserCombinator["Choice", {p_}, _]] := eNode[p];
	eRaw[ParserCombinator["Choice", ps_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[a], 0}}, eNode[First[ps]], {{8, Lbl[b], 0}, Mark[a]}, eRawChoiceTail[Rest[ps]], {Mark[b]}]
	];
	eRawChoiceTail[{p_}] := eNode[p];
	eRawChoiceTail[ps_] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[a], 0}}, eNode[First[ps]], {{8, Lbl[b], 0}, Mark[a]}, eRawChoiceTail[Rest[ps]], {Mark[b]}]
	];
	eRaw[ParserCombinator["Many", p_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[b], 0}, Mark[a]}, eNode[p], {{13, Lbl[a], 0}, Mark[b]}]
	];
	eRaw[ParserCombinator["Some", p_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[eNode[p], {{5, Lbl[b], 0}, Mark[a]}, eNode[p], {{13, Lbl[a], 0}, Mark[b]}]
	];
	eRaw[ParserCombinator["Optional", p_, _]] := Module[{a = fresh[]}, Join[{{5, Lbl[a], 0}}, eNode[p], {{8, Lbl[a], 0}, Mark[a]}]];
	eRaw[ParserCombinator["Between", {o_, p_, c_}, _]] := Join[eNode[o], eNode[p], eNode[c]];
	eRaw[ParserCombinator["Recursive", hh_Hold, _]] := {{6, Lbl[getNtLbl[hh]], 0}};
	eRaw[ParserCombinator["Lookahead", p_, _]] := Module[{a = fresh[], b = fresh[]},
		Join[{{5, Lbl[a], 0}}, eRec[p], {{14, Lbl[b], 0}, Mark[a], {9, 0, 0}, Mark[b]}]
	];
	eRaw[ParserCombinator["NotFollowedBy", p_, _]] := Module[{a = fresh[]}, Join[{{5, Lbl[a], 0}}, eRec[p], {{15, 0, 0}, Mark[a]}]];
	eRaw[ParserCombinator["Action", {p_, _}, _]] := eNode[p];
	eRaw[ParserCombinator["Try", p_, _]] := eNode[p];
	eRaw[ParserCombinator[t : ("SepBy" | "SepBy1"), {p_, sep_}, _]] := Module[{a = fresh[], b = fresh[], c = fresh[]},
		(* the separator is recognition-only (its value is dropped), but its
			recursive calls hit capture-emitting blocks; CapPush/CapPop (23/24)
			discard those so they don't leak into the SepBy result. *)
		With[{core = Join[eNode[p], {{5, Lbl[b], 0}, Mark[a], {23, 0, 0}}, eRec[sep], {{24, 0, 0}}, eNode[p], {{13, Lbl[a], 0}, Mark[b]}]},
			If[t === "SepBy", Join[{{5, Lbl[c], 0}}, core, {{8, Lbl[c], 0}, Mark[c]}], core]
		]
	];
	eRaw[ParserCombinator[("ChainLeft" | "ChainRight"), {p_, op_}, _]] := Module[{a = fresh[], b = fresh[]},
		Join[eNode[p], {{5, Lbl[b], 0}, Mark[a]}, eNode[op], eNode[p], {{13, Lbl[a], 0}, Mark[b]}]
	];
	eRaw[ParserCombinator["ChoiceLongest", ps_, _]] := emitLongest[ps, eNode];
	eRaw[other_] := Throw[other, pegFail];

	rootLbl = fresh[];
	blocks = Join[{{6, Lbl[rootLbl], 0}, {10, 0, 0}}, {Mark[rootLbl]}, eNode[pegLower[root]], {{7, 0, 0}}];
	While[ntQueue =!= {},
		h = First[ntQueue]; ntQueue = Rest[ntQueue];
		blocks = Join[blocks, {Mark[ntLbl[h]]}, eNode[pegLower[ReleaseHold[h]]], {{7, 0, 0}}]
	];
	instrs = blocks;
	Module[{ip = 1, labelIp = <||>, real},
		Scan[If[MatchQ[#, Mark[_]], labelIp[#[[1]]] = ip, ip += 3] &, instrs];
		real = DeleteCases[instrs, Mark[_]] /. Lbl[id_] :> labelIp[id];
		<|"Prog" -> Flatten[real], "Classes" -> If[classRows === {}, {Table[0, {128}]}, classRows],
			"ClassPats" -> classPats, "Spec" -> specTable
		|>
	]
]

(* events -> capture tree, via a single O(n) recursive descent over the
	balanced open/close event list (an earlier MapAt-per-close version was
	O(n*depth) and slow on the large grammars). *)
pegBuildTree[events_] := Module[{i = 1, parse},
	parse[] := Module[{id = events[[i, 1]], start = events[[i, 2]], kids = Internal`Bag[]},
		i++;
		While[events[[i, 1]] > 0, Internal`StuffBag[kids, parse[]]];
		With[{node = <|"id" -> id, "start" -> start, "end" -> events[[i, 2]],
						"ch" -> Internal`BagPart[kids, All]
		|>
		}, i++; node
		]
	];
	parse[]
]

(* rebuild the result from the capture tree - same shaping as the interpreter *)
pegRebuild[node_, input_, spec_] := Module[{rec = spec[node["id"]], type, ch = node["ch"], r},
	type = rec[[1]];
	Switch[type,
		"Literal", rec[[2]],
		"Character", StringTake[input, {node["start"], node["end"] - 1}],
		"Sequence", pegRebuild[#, input, spec] & /@ ch,
		"Choice" | "ChoiceLongest", pegRebuild[First[ch], input, spec],
		"Many" | "Some", pegRebuild[#, input, spec] & /@ ch,
		"Optional", If[ch === {}, Missing["NoMatch"], pegRebuild[First[ch], input, spec]],
		"Between", pegRebuild[ch[[2]], input, spec],
		"Action", (r = pegRebuild[First[ch], input, spec]; With[{f = rec[[2]]}, If[ListQ[r], f @@ r, f[r]]]),
		"Try", pegRebuild[First[ch], input, spec],
		"Lookahead" | "NotFollowedBy", Null,
		"Succeed", rec[[2]],
		"SepBy" | "SepBy1", pegRebuild[#, input, spec] & /@ ch,
		"ChainLeft", Fold[Function[{acc, k}, (pegRebuild[ch[[k]], input, spec])[acc, pegRebuild[ch[[k + 1]], input, spec]]],
			pegRebuild[ch[[1]], input, spec], Range[2, Length[ch], 2]
		],
		"ChainRight", Module[{vals = pegRebuild[#, input, spec] & /@ ch[[1 ;; ;; 2]], ops = pegRebuild[#, input, spec] & /@ ch[[2 ;; ;; 2]]},
			Fold[Function[{acc, i}, ops[[i]][vals[[i]], acc]], Last[vals], Reverse@Range[Length[ops]]]
		],
		_, rec
	]
]

(* the runnable "Code" closure for a PEG-VM-compiled parser. compiledData
	is <|Prog, Classes, ClassPats, Spec|>; returns parseOk/parseErr.

	The char-class table only covers ASCII (1..128). When the input has
	non-ASCII codes we extend it at parse time: classify each distinct
	non-ASCII code with the interpreter's own charMatchesQ (so it stays
	exactly equivalent), append those columns, and remap the codes to the
	new column indices. Safe because the grammar's Char/Range opcodes are
	all ASCII (they never compare a code > 128). *)
pegCodeFn[compiledData_] := Function[{input, pos},
	Module[{codes = ToCharacterCode[input], classes = compiledData["Classes"],
			pats = Lookup[compiledData, "ClassPats", {}], highs, len, out, fp, nc, events
	},
		highs = DeleteDuplicates[Select[codes, # > 128 &]];
		If[highs =!= {} && pats =!= {},
			Module[{nh = Length[highs], extra},
				extra = Outer[Boole[charMatchesQ[FromCharacterCode[#2], #1]] &, pats, highs, 1];
				classes = Join[classes, extra, 2];
				codes = codes /. Thread[highs -> (128 + Range[nh])]
			]
		];
		len = Length[codes];
		out = pegMachine[compiledData["Prog"], codes, classes, pos,
			Max[2000, 4 len], Max[8000, 24 len], Max[5000000, 30000 len]
		];
		fp = out[[1]];
		If[ fp < 0,
			parseErr[pos, "<parse failed>", safeChar[input, pos]],
			nc = out[[2]];
			events = Transpose[{out[[3 ;; 2 + nc]], out[[3 + nc ;; 2 + 2 nc]]}];
			parseOk[pegRebuild[pegBuildTree[events], input, compiledData["Spec"]], fp]
		]
	]
]

pegParserCompile[pc_] := Module[{data = Catch[pegCompile[pc], pegFail, $pegUnsupported &]},
	If[ data === $pegUnsupported,
		Message[ParserCompile::nopeg, pc]; cgInterpFallback[pc],
		ParserCombinator[pc[[1]], pc[[2]], Append[pc[[3]], "Code" -> pegCodeFn[data]]]
	]
]

ParserCompile::nopeg = "Parser `` uses a node the PEG-VM backend does not support; falling back to interpretive evaluation."


ParserCompile::nocompile = "Failed to FunctionCompile parser ``; falling back to interpretive evaluation."
ParserCompile::infloop = "Parser `` loops forever (repetition of a parser that can succeed without consuming input); not compilable."

Options[ParserCompile] = {"Recursive" -> Automatic, Method -> Automatic}

ParserCompile[pc_ParserCombinator, OptionsPattern[]] :=
	Module[{recOpt = OptionValue["Recursive"], method = OptionValue[Method], isRec, fn},
		isRec = ! FreeQ[pc, ParserCombinator["Recursive", _, _]];
		Which[
			(* PEG-VM backend: lowers to an integer instruction table run on
				the once-compiled parsing machine. Scales to any grammar size
				(LaTeX/TPTP), unlike the FunctionCompile backend. *)
			method === "PEGVM",
				pegParserCompile[pc],
			(* recursive grammar: only attempt the (slow) mutual-recursion
				codegen when explicitly asked; otherwise stay interpretive. *)
			isRec && recOpt =!= True,
				cgInterpFallback[pc],
			isRec,
				fn = Catch[Catch[cgAssembleRec[pc], cgFail, $cgUnsupported &], cgInfloop, $cgInfloopHit &];
				cgFinishCompile[pc, fn, FunctionCompile @@ # &],
			True,
				fn = Catch[Catch[cgAssemble[pc], cgFail, $cgUnsupported &], cgInfloop, $cgInfloopHit &];
				cgFinishCompile[pc, fn, FunctionCompile]
		]
	]

(* shared tail: turn an assembled spec into a compiled ParserCombinator,
	or fall back / message as appropriate. compileFn applies FunctionCompile
	in the shape the spec needs (a function, or {decls, root}). *)
cgFinishCompile[pc_, fn_, compileFn_] := Module[{cf},
	Which[
		fn === $cgInfloopHit, Message[ParserCompile::infloop, pc]; $Failed,
		fn === $cgUnsupported, cgInterpFallback[pc],
		True,
			cf = Quiet @ Check[compileFn[fn], $Failed];
			If[ MatchQ[cf, _CompiledCodeFunction],
				ParserCombinator[pc[[1]], pc[[2]], Append[pc[[3]], "Code" -> cgShim[pc, cf]]],
				Message[ParserCompile::nocompile, pc];
				cgInterpFallback[pc]
			]
	]
]

cgInterpFallback[pc_] := ParserCombinator[pc[[1]], pc[[2]],
	Append[pc[[3]], "Code" -> Function[{input, pos},
		interpret[ParserCombinator[pc[[1]], pc[[2]], KeyDrop[pc[[3]], "Code"]], input, pos]
	]]
]


(* ::Section:: *)
(*SummaryBox formatter*)

(* Modelled on the PAdicNumber / FiniteFieldElement convention. *)

arity[args_List] := Length[args]
arity[_] := 1

briefArg[ParserCombinator[t_String, _, _]] :=
	Style[t, FontWeight -> "Bold"]
briefArg[s_String] := "\"" <> s <> "\""
briefArg[expr_] := Short[ToString[expr, InputForm], 20]

structureSketch[type_String, args_List] :=
	Row[{type, "[", Row[Riffle[briefArg /@ args, ", "]], "]"}]
structureSketch[type_String, arg_] :=
	Row[{type, "[", briefArg[arg], "]"}]

colorFor[t_String] := Replace[
	t,
	{
		"Literal" | "Character" | "Succeed" | "Fail" -> StandardBlue,
		"Sequence" -> StandardOrange,
		"Choice" -> StandardPurple,
		"Many" | "Some" | "Optional" -> StandardGreen,
		"Between" -> StandardYellow,
		"ChainLeft" | "ChainRight" | "OperatorTable" -> StandardPink,
		"Action" | "Capture" -> StandardRed,
		_ -> StandardGray
	}
]

parserIcon[type_String] :=
	Graphics[
		{colorFor[type], Disk[]},
		ImageSize -> Dynamic[{Automatic,
			3.5 CurrentValue["FontCapHeight"] / AbsoluteCurrentValue[Magnification]
		}],
		PlotRangePadding -> None
	]

ParserCombinator /: MakeBoxes[
	pc : ParserCombinator[type_String, args_, opts_Association],
	form : (StandardForm | TraditionalForm)
] :=
	BoxForm`ArrangeSummaryBox[
		ParserCombinator, pc, parserIcon[type],
		{
			BoxForm`SummaryItem[{"Type: ", type}],
			BoxForm`SummaryItem[{"Arity: ", arity[args]}],
			BoxForm`SummaryItem[{"Compiled: ", KeyExistsQ[opts, "Code"]}]
		},
		{
			BoxForm`SummaryItem[{"Structure: ", structureSketch[type, args]}],
			BoxForm`SummaryItem[{"Options: ", KeyDrop[opts, "Code"]}]
		},
		form
	]


End[]

EndPackage[]

(* LaTeX, EBNF, AST, and TPTP sub-modules all BeginPackage["Wolfram`Parser`"]
	and add their public symbols (LaTeXMathParse / LaTeXMathParser /
	EBNFParse / EBNFRules / TPTPImport; the standard-AST vocabulary LeafNode /
	CallNode / ... / ASTAlgebra / ToCodeParser / RecCell / SpannedToken) to the
	root context, so a single Needs["Wolfram`Parser`"] loads everything. *)
(* Eager-load the parser-zoo language front-ends (Calculator / JSON / Lisp / Lambda /
	Brainfuck / OpenQASM), each in a Wolfram`Parser`Languages`<Lang>` subcontext, so a single
	Needs["Wolfram`Parser`"] also makes CalculatorEval / JSONImport / ... available. Those files
	BeginPackage with a {"Wolfram`Parser`"} dependency; this root context is not yet on $Packages
	mid-load, so mark it loaded first to keep that dependency's Needs a no-op rather than a
	recursive re-Get of this file. Where WolframLanguageReader.wl loads this file, the core is
	followed by the AST vocabulary and the Wolfram Language's grammar and reader alone; where
	$ebnfOnly is True, by the AST vocabulary and the EBNF reader alone, for a tool that reads the
	grammar the languages' tables are made from, as dev/freeze-syntax.wls does. *)
Get[FileNameJoin[{DirectoryName[$InputFileName], "AST.wl"}]];
Which[
	TrueQ[Wolfram`Parser`Private`$wolframLanguageOnly],
	If[! MemberQ[$Packages, "Wolfram`Parser`"], AppendTo[$Packages, "Wolfram`Parser`"]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Languages", "WolframLanguage.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Languages", "WolframLanguageFast.wl"}]];
	(* the tokens are an editor's, which a kernel that only reads does not call: their file loads at the first
		call of WolframLanguageTokens, whose definitions then follow this one, which no longer holds *)
	Wolfram`Parser`Private`$tokensFile = FileNameJoin[{DirectoryName[$InputFileName], "Languages", "WolframLanguageTokens.wl"}];
	Wolfram`Parser`Private`loadTokens[] := With[{file = Wolfram`Parser`Private`$tokensFile},
		Wolfram`Parser`Private`$tokensFile = None;
		StringQ[file] && (Get[file]; True)
	];
	Wolfram`Parser`Languages`WolframLanguage`WolframLanguageTokens[Wolfram`Parser`Private`arguments___] /; Wolfram`Parser`Private`loadTokens[] :=
		Wolfram`Parser`Languages`WolframLanguage`WolframLanguageTokens[Wolfram`Parser`Private`arguments],
	TrueQ[Wolfram`Parser`Private`$ebnfOnly],
	Get[FileNameJoin[{DirectoryName[$InputFileName], "EBNF.wl"}]],
	True,
	Get[FileNameJoin[{DirectoryName[$InputFileName], "LaTeX.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "EBNF.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "TPTP.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Markdown.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "StringPatterns.wl"}]];
	If[! MemberQ[$Packages, "Wolfram`Parser`"], AppendTo[$Packages, "Wolfram`Parser`"]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Languages", "init.wl"}]];
	(* the MathML reader reads through two of the languages: XML and the Wolfram Language *)
	Get[FileNameJoin[{DirectoryName[$InputFileName], "MathML.wl"}]]
];
