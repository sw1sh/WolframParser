(* ::Package:: *)

(* HTML tokenization and an error-tolerant tree builder for symbolic XML. The
   tokenizer reads the HTML syntax; the builder also preserves the whitespace
   and symbolic-XML conventions observed in Import[..., {"HTML", "XMLObject"}]. *)

BeginPackage["Wolfram`Parser`Languages`HTML`"]

HTMLRead::usage = "HTMLRead[text] reads HTML to XMLObject[\"Document\"][prolog, root, epilog], with XMLElement nodes and string text. The options \"PreserveComments\" and \"PreserveDoctype\" retain those tokens as symbolic XML."
HTMLMetaCharset::usage = "HTMLMetaCharset[text] gives the first declared HTML meta charset in an ASCII-compatible prefix, or None."

Begin["`Private`"]

$htmlDirectory = DirectoryName[$InputFileName]
$htmlSpace = {9, 10, 12, 13, 32}
$htmlWhitespace = Alternatives @@ (FromCharacterCode /@ $htmlSpace)
$replacementCharacter = "\:fffd"

asciiLetterQ[code_] := 65 <= code <= 90 || 97 <= code <= 122
asciiDigitQ[code_] := 48 <= code <= 57
asciiAlphanumericQ[code_] := asciiLetterQ[code] || asciiDigitQ[code]
hexDigitQ[code_] := asciiDigitQ[code] || 65 <= code <= 70 || 97 <= code <= 102
whitespaceQ[text_String] := StringMatchQ[text, RepeatedNull[$htmlWhitespace]]

(* ::Section:: *)
(*Character references*)

entityRows[file_] := StringSplit[ByteArrayToString[ReadByteArray[FileNameJoin[{$htmlDirectory, file}]], "UTF-8"], "\n"]
entityValue[codes_] := FromCharacterCode[FromDigits /@ StringSplit[codes, " "]]

(* WHATWG entities.json supplies the differences from the existing MathML file.
   Rows with a semicolon override a value, bare names allow omission of the
   semicolon, and names prefixed with '-' occur only in the MathML table. *)
entityTables[] := Module[{rows, overrides, removed, legacy, entities},
	rows = StringSplit[#, "\t"] & /@ entityRows["HTMLNamedReferences.tsv"];
	overrides = Cases[rows, {name_, codes_} :> StringDrop[name, -1] -> entityValue[codes]];
	removed = Cases[rows, {name_} /; StringStartsQ[name, "-"] :> StringDrop[name, 1]];
	legacy = Cases[rows, {name_} /; ! StringStartsQ[name, "-"] :> name];
	entities = Join[
		KeyDrop[Association[Function[row, First[row] -> entityValue[Last[row]]] /@ (StringSplit[#, "\t"] & /@ entityRows["MathMLEntities.tsv"])], removed],
		Association[overrides]
	];
	{entities, KeyTake[entities, legacy]}
]
$entityTables := $entityTables = entityTables[]

(* HTML remaps the C1 numeric references through Windows-1252. *)
$c1 = {8364, 129, 8218, 402, 8222, 8230, 8224, 8225, 710, 8240, 352, 8249, 338, 141, 381, 143,
	144, 8216, 8217, 8220, 8221, 8226, 8211, 8212, 732, 8482, 353, 8250, 339, 157, 382, 376}

numericCharacter[code_] := Which[
	code === 0 || 55296 <= code <= 57343 || code > 1114111, $replacementCharacter,
	128 <= code <= 159, FromCharacterCode[$c1[[code - 127]]],
	True, FromCharacterCode[code]
]

numericReference[start_] := Module[{end = start, value = 0, digit, base = 10, test = asciiDigitQ, digits},
	If[MemberQ[{88, 120}, at[end]], ++end; base = 16; test = hexDigitQ];
	digits = end;
	While[test[at[end]],
		digit = at[end++];
		If[value <= 1114111, value = base value + Which[digit <= 57, digit - 48, digit <= 70, digit - 55, True, digit - 87]]
	];
	If[end === digits, None, {numericCharacter[value], end + Boole[at[end] === 59]}]
]

namedReference[text_, start_, attribute_] := Module[{end = start, name, value, tables},
	(* The longest semicolon-terminated name in the inventory has 31 letters. *)
	While[end < start + 31 && asciiAlphanumericQ[at[end]], ++end];
	If[end === start, Return[None]];
	tables = $entityTables;
	If[at[end] === 59,
		name = StringTake[text, {start, end - 1}];
		value = Lookup[First[tables], name, None];
		If[value =!= None, Return[{value, end + 1}]]
	];
	(* The longest legacy name with an optional semicolon has six letters. *)
	end = Min[end, start + 6];
	While[end > start,
		value = Lookup[Last[tables], StringTake[text, {start, end - 1}], None];
		If[value =!= None,
			Return[If[attribute && (asciiAlphanumericQ[at[end]] || at[end] === 61), None, {value, end}]]
		];
		--end
	];
	None
]

decodeReferences[text_String, attribute_: False] := Module[{positions, start = 1, chunks, result},
	positions = StringPosition[text, "&"];
	If[positions === {}, Return[text]];
	chunks = Block[{$codes = ToCharacterCode[text], $length = StringLength[text]},
		Last[Reap[Do[
			With[{amp = First[position]},
				If[amp >= start,
					result = If[at[amp + 1] === 35, numericReference[amp + 2], namedReference[text, amp + 1, attribute]];
					If[result =!= None,
						If[amp > start, Sow[StringTake[text, {start, amp - 1}]]];
						Sow[First[result]];
						start = Last[result]
					]
				]
			], {position, positions}];
			If[start <= $length, Sow[StringTake[text, {start, $length}]]]
		]]
	];
	If[chunks === {}, "", StringJoin[First[chunks]]]
]

(* ::Section:: *)
(*Tokenizer*)

at[index_] := If[1 <= index <= $length, $codes[[index]], -1]
slice[start_, end_] := If[start < end, StringTake[$source, {start, end - 1}], ""]
skipSpace[] := While[$cursor <= $length && MemberQ[$htmlSpace, $codes[[$cursor]]], ++$cursor]
advanceTo[stops_] := While[$cursor <= $length && ! MemberQ[stops, $codes[[$cursor]]], ++$cursor]
startsWith[text_] := $cursor + StringLength[text] - 1 <= $length && slice[$cursor, $cursor + StringLength[text]] === text
$tagEnd = Join[$htmlSpace, {47, 62}]
$attributeEnd = Join[$tagEnd, {61}]
$unquotedEnd = Append[$htmlSpace, 62]
$void = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr", "frame", "keygen"}
$rawText = {"script", "style", "xmp", "iframe", "noembed", "noframes"}
$rcdata = {"title", "textarea"}

(* Text can jump to the next markup candidate. Tag and raw-text checks still
   decide whether a less-than sign begins markup. The scan cursor only moves
   forward, so each position is visited once. *)
anglePositions[source_String] := Append[First /@ StringPosition[source, "<"], StringLength[source] + 1]

advanceText[] := (
	While[$angles[[$angleIndex]] < $cursor, ++$angleIndex];
	$cursor = $angles[[$angleIndex]]
)

tokenize[source_String, emit_] := Block[
	{$source = source, $codes = ToCharacterCode[source], $length = StringLength[source], $cursor = 1, $emit = emit,
		$angles = anglePositions[source], $angleIndex = 1},
	While[$cursor <= $length,
		If[at[$cursor] === 60, readMarkup[], readTextToken[]]
	]
]

readTextToken[] := With[{start = $cursor},
	advanceText[];
	$emit["text", decodeReferences[slice[start, $cursor]]]
]

readMarkup[] := Which[
	asciiLetterQ[at[$cursor + 1]], ++$cursor; readTag[False],
	at[$cursor + 1] === 47 && asciiLetterQ[at[$cursor + 2]], $cursor += 2; readTag[True],
	startsWith["<!--"], $cursor += 4; readComment[],
	ToLowerCase[slice[$cursor, Min[$cursor + 9, $length + 1]]] === "<!doctype", $cursor += 9; readDoctype[],
	MemberQ[{33, 63}, at[$cursor + 1]], $cursor += If[at[$cursor + 1] === 33, 2, 1]; readBogusComment[],
	at[$cursor + 1] === 47 && at[$cursor + 2] === 62, $cursor += 3,
	at[$cursor + 1] === 47 && $cursor + 2 <= $length, $cursor += 2; readBogusComment[],
	True, ++$cursor; $emit["text", "<"]
]

readComment[] := Module[{start = $cursor, end},
	If[at[$cursor] =!= 62,
		While[$cursor <= $length,
			advanceTo[{45}];
			If[startsWith["-->"] || startsWith["--!>"] || $cursor === start && startsWith["->"], Break[]];
			If[$cursor <= $length, ++$cursor]
		]
	];
	end = $cursor;
	$cursor += Which[startsWith["-->"], 3, startsWith["--!>"], 4, startsWith["->"], 2, at[$cursor] === 62, 1, True, 0];
	$emit["comment", slice[start, end]]
]

readBogusComment[] := With[{start = $cursor},
	advanceTo[{62}];
	$emit["comment", slice[start, $cursor]];
	++$cursor
]

readDoctype[] := Module[{start, name, external, identifiers},
	skipSpace[];
	start = $cursor;
	advanceTo[Append[$htmlSpace, 62]];
	name = ToLowerCase[slice[start, $cursor]];
	skipSpace[];
	start = $cursor;
	advanceTo[Join[$htmlSpace, {34, 39, 62}]];
	external = ToLowerCase[slice[start, $cursor]];
	identifiers = Switch[external,
		"public", With[{public = readDoctypeIdentifier[], system = readDoctypeIdentifier[]},
			DeleteCases[{"Public" -> public, "System" -> system}, _ -> None]],
		"system", DeleteCases[{"System" -> readDoctypeIdentifier[]}, _ -> None],
		_, {}
	];
	advanceTo[{62}];
	++$cursor;
	$emit["doctype", name, identifiers]
]

readDoctypeIdentifier[] := Module[{start, quote},
	skipSpace[];
	quote = at[$cursor];
	If[! MemberQ[{34, 39}, quote], Return[None]];
	start = ++$cursor;
	advanceTo[{quote, 62}];
	If[at[$cursor] =!= quote, Return[None]];
	With[{text = slice[start, $cursor]}, ++$cursor; text]
]

readTag[closing_] := Module[{start = $cursor, name, attrs, selfClosing = False},
	advanceTo[$tagEnd];
	name = ToLowerCase[slice[start, $cursor]];
	attrs = If[at[$cursor] === 62, {},
		First[Last[Reap[
			While[$cursor <= $length,
				skipSpace[];
				Which[
					at[$cursor] === 62, Break[],
					at[$cursor] === 47, ++$cursor; If[at[$cursor] === 62, selfClosing = True; Break[]],
					$cursor <= $length, Sow[readAttribute[]]
				]
			]
		]], {}]
	];
	If[$cursor > $length, Return[]];
	++$cursor;
	If[closing,
		$emit["end", name],
		$emit["start", name, Normal[Association[attrs]], selfClosing];
		If[! selfClosing && MemberQ[Join[$rawText, $rcdata, {"plaintext"}], name], readRawText[name]]
	]
]

readAttribute[] := Module[{start = $cursor, name, value, quote},
	++$cursor;
	advanceTo[$attributeEnd];
	name = ToLowerCase[slice[start, $cursor]];
	skipSpace[];
	If[at[$cursor] =!= 61, Return[name -> name]];
	++$cursor;
	skipSpace[];
	quote = at[$cursor];
	value = If[MemberQ[{34, 39}, quote],
		start = ++$cursor;
		advanceTo[{quote}];
		With[{text = slice[start, $cursor]}, ++$cursor; text],
		start = $cursor;
		advanceTo[$unquotedEnd];
		slice[start, $cursor]
	];
	name -> decodeReferences[
		If[StringFreeQ[value, $htmlWhitespace], value, StringTrim[StringReplace[value, Repeated[$htmlWhitespace] -> " "], $htmlWhitespace ..]],
		True
	]
]

readRawText[name_] := Module[{start = $cursor, endPrefix = "</" <> name, width = StringLength[name] + 2, value},
	If[name === "plaintext",
		$cursor = $length + 1,
		While[$cursor <= $length,
			advanceText[];
			If[$cursor + width <= $length && at[$cursor + 1] === 47 && MemberQ[$tagEnd, at[$cursor + width]] &&
				ToLowerCase[slice[$cursor, $cursor + width]] === endPrefix, Break[]];
			If[$cursor <= $length, ++$cursor]
		]
	];
	value = slice[start, $cursor];
	If[value =!= "", $emit["text", If[MemberQ[$rcdata, name], decodeReferences[value], value]]]
]

(* ::Section:: *)
(*Tree construction*)

$xmlns = {"http://www.w3.org/2000/xmlns/", "xmlns"} -> "http://www.w3.org/1999/xhtml"
$headItems = {"base", "basefont", "bgsound", "link", "meta", "style", "title", "script", "noscript", "template"}
$paragraphClosers = {"address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl",
	"fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup",
	"hr", "main", "menu", "nav", "ol", "p", "pre", "search", "section", "summary", "table", "ul"}
$scopeBoundary = {"html", "table", "td", "th", "button", "template", "object", "applet", "marquee"}
$formatting = {"a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u"}
$defaults = <|
	"a" -> {"shape" -> "rect"}, "area" -> {"shape" -> "rect"}, "br" -> {"clear" -> "none"},
	"button" -> {"type" -> "submit"}, "form" -> {"enctype" -> "application/x-www-form-urlencoded", "method" -> "get"},
	"iframe" -> {"frameborder" -> "1", "scrolling" -> "auto"}, "input" -> {"type" -> "text"},
	"td" -> {"colspan" -> "1", "rowspan" -> "1"}, "th" -> {"colspan" -> "1", "rowspan" -> "1"}
|>

attributes[name_, attrs_] := With[{defaults = Lookup[$defaults, name, {}]},
	If[defaults === {},
		attrs,
		Normal[Join[Association[defaults], Association[attrs]]]
	]
]

(* Each open element has a unique child stream, so long sibling lists are
   collected once instead of copied as each sibling arrives. *)
openElement[name_, attrs_] := Module[{id = ++$nextNode},
	Sow[childNode[id], Last[$stack][[3]]];
	Sow[{name, attrs}, -id];
	AppendTo[$stack, {name, attrs, id}]
]
popThrough[index_] := ($stack = Take[$stack, index - 1])
stackIndex[tags_, boundary_: {}] := Module[{index = Length[$stack], name},
	While[index >= 2,
		name = $stack[[index, 1]];
		If[MemberQ[tags, name], Return[index]];
		If[MemberQ[boundary, name], Break[]];
		--index
	];
	None
]
closeScoped[tags_, boundary_] := With[{index = stackIndex[tags, boundary]}, If[IntegerQ[index], popThrough[index]]]

beginSection[name_, attrs_] := (
	$stack = Take[$stack, 1];
	$section = name;
	openElement[name, attrs]
)

prepareBody[] := If[$section =!= "body", beginSection["body", {}]];

implyEnds[name_] := (
	If[MemberQ[$paragraphClosers, name] || MemberQ[{"li", "dt", "dd"}, name],
		closeScoped[{"p"}, $scopeBoundary]
	];
	Switch[name,
		"li", closeScoped[{"li"}, Join[$scopeBoundary, {"ol", "ul", "menu"}]],
		"dt" | "dd", closeScoped[{"dt", "dd"}, Join[$scopeBoundary, {"dl"}]],
		"tr", closeScoped[{"tr"}, {"table", "tbody", "thead", "tfoot"}],
		"td" | "th", closeScoped[{"td", "th"}, {"tr", "table", "tbody", "thead", "tfoot"}],
		"thead" | "tbody" | "tfoot", closeScoped[{"thead", "tbody", "tfoot"}, {"table"}],
		"option", closeScoped[{"option"}, {"select", "datalist", "optgroup"}],
		"optgroup",
			closeScoped[{"option"}, {"select", "optgroup"}];
			closeScoped[{"optgroup"}, {"select"}],
		"h1" | "h2" | "h3" | "h4" | "h5" | "h6",
			If[MemberQ[{"h1", "h2", "h3", "h4", "h5", "h6"}, Last[$stack][[1]]], popThrough[Length[$stack]]]
	]
)

resumeFormatting[] := (
	Scan[openElement[#[[1]], #[[2]]] &, $pendingFormatting];
	$pendingFormatting = {}
)

startElement[name_, attrs_, selfClosing_] := Module[{sectionTag, index},
	sectionTag = MemberQ[{"html", "head", "body"}, name];
	If[sectionTag, $explicitDocument = True];
	Switch[name,
		"html", $rootAttributes = Normal[Join[Association[$rootAttributes], Association[attrs]]]; Return[],
		"head", If[$section === "before", beginSection["head", attrs]]; Return[],
		"body", If[! MemberQ[{"body", "afterBody", "afterHTML"}, $section], beginSection["body", attrs]]; Return[]
	];
	Which[
		$section === "before" && MemberQ[$headItems, name], beginSection["head", {}],
		$section === "head" && Length[$stack] === 2 && ! MemberQ[$headItems, name], prepareBody[],
		MemberQ[{"before", "afterHead"}, $section], prepareBody[],
		MemberQ[{"afterBody", "afterHTML"}, $section], $section = "body"
	];
	If[$section === "body",
		implyEnds[name];
		If[MemberQ[$formatting, name] || ! MemberQ[$paragraphClosers, name], resumeFormatting[]];
		If[name === "a",
			index = stackIndex[{"a"}, $scopeBoundary];
			If[IntegerQ[index], endElement["a"]; resumeFormatting[]]
		]
	];
	openElement[name, attributes[name, attrs]];
	If[selfClosing || MemberQ[$void, name], popThrough[Length[$stack]]]
]

endElement[name_] := Module[{index},
	Switch[name,
		"html", $section = "afterHTML"; Return[],
		"body", If[$section === "body", $section = "afterBody"]; Return[],
		"head", If[$section === "head", $stack = Take[$stack, 1]; $section = "afterHead"]; Return[]
	];
	If[MemberQ[$void, name], Return[]];
	index = stackIndex[{name}];
	If[! IntegerQ[index],
		$pendingFormatting = Select[$pendingFormatting, First[#] =!= name &];
		Return[]
	];
	If[MemberQ[$formatting, name] && index < Length[$stack],
		$pendingFormatting = Join[Select[Drop[$stack, index], MemberQ[$formatting, First[#]] &], $pendingFormatting]
	];
	popThrough[index]
]

treeToken["start", name_, attrs_, selfClosing_] := startElement[name, attrs, selfClosing]
treeToken["end", name_] := endElement[name]
treeToken["text", text_] := (
	Which[
		MemberQ[{"before", "afterHead"}, $section], If[whitespaceQ[text], Return[], prepareBody[]],
		$section === "head" && Length[$stack] === 2, If[whitespaceQ[text], Return[], prepareBody[]],
		MemberQ[{"afterBody", "afterHTML"}, $section], If[whitespaceQ[text], Return[], $section = "body"]
	];
	If[$pendingFormatting =!= {} && ! whitespaceQ[text], resumeFormatting[]];
	Sow[text, Last[$stack][[3]]]
)
treeToken["comment", text_] /; $preserveComments := Switch[$section,
	"before", Sow[XMLObject["Comment"][text], "prolog"],
	"afterHTML", Sow[XMLObject["Comment"][text], "epilog"],
	_, Sow[XMLObject["Comment"][text], Last[$stack][[3]]]
]
treeToken["doctype", name_, identifiers_] := (
	$explicitDocument = True;
	If[$preserveDoctype && $section === "before" && name =!= "",
		Sow[XMLObject["Doctype"][name, Sequence @@ identifiers], "prolog"]
	]
)
treeToken[_, ___] := Null

mergeText[items_] := Map[
	If[StringQ[First[#]], StringJoin[#], Splice[#]] &,
	SplitBy[items, StringQ]
]

materialize[id_, streams_] := With[{meta = First[streams[-id]]},
	XMLElement[First[meta], Last[meta], children[id, streams]]
]
children[id_, streams_] := mergeText[Replace[Lookup[streams, id, {}], childNode[node_] :> materialize[node, streams], {1}]]

rootAttributes[attrs_] := Append[DeleteCases[attrs, "xmlns" -> _], Replace[Lookup[attrs, "xmlns", None],
	{None -> $xmlns, uri_String :> First[$xmlns] -> uri}]]
(* W15 represents a lone HTML5 article or other custom root without the
   synthetic html/body wrapper used for fragments of legacy HTML. *)
$fragmentRoots = {"article", "aside", "details", "dialog", "figure", "footer", "header", "main", "nav", "section", "summary"}
rootElement[nodes_, attrs_, explicit_] := Module[{body, candidate},
	If[! explicit && MatchQ[nodes, {XMLElement["body", {}, _List]}],
		body = First[nodes][[3]];
		candidate = Select[body, ! StringQ[#] || ! whitespaceQ[#] &];
		If[MatchQ[candidate, {XMLElement[_String, _, _]}] &&
			(MemberQ[$fragmentRoots, candidate[[1, 1]]] || StringContainsQ[candidate[[1, 1]], "-"]),
			Return[XMLElement[candidate[[1, 1]], rootAttributes[candidate[[1, 2]]], candidate[[1, 3]]]]
		]
	];
	XMLElement["html", rootAttributes[attrs], nodes]
]

Options[HTMLRead] = {"PreserveComments" -> False, "PreserveDoctype" -> False}

HTMLRead[text_String, OptionsPattern[]] := Block[
	{$stack = {{"html", {}, 1}}, $nextNode = 1, $section = "before",
		$rootAttributes = {}, $explicitDocument = False, $pendingFormatting = {},
		$preserveComments = TrueQ[OptionValue["PreserveComments"]], $preserveDoctype = TrueQ[OptionValue["PreserveDoctype"]]},
	Module[{source, streams, declaration, root},
		source = StringReplace[StringDelete[text, StartOfString ~~ "\:feff"],
			{"\r\n" -> "\n", "\r" -> "\n", FromCharacterCode[0] -> $replacementCharacter}];
		streams = Association[Last[Reap[
			tokenize[source, treeToken];
			If[$section === "before", beginSection["body", {}]],
			_, Rule
		]]];
		root = rootElement[children[1, streams], $rootAttributes, $explicitDocument];
		declaration = If[AnyTrue[Cases[root, _String, Infinity], Max[ToCharacterCode[#]] > 255 &],
			XMLObject["Declaration"]["Version" -> "1.0", "Encoding" -> "UTF-8", "Standalone" -> "yes"],
			XMLObject["Declaration"]["Version" -> "1.0", "Standalone" -> "yes"]
		];
		XMLObject["Document"][Prepend[Lookup[streams, "prolog", {}], declaration], root, Lookup[streams, "epilog", {}]]
	]
]

(* The caller supplies the first bytes decoded as ASCII-compatible text.
   Reusing the tokenizer excludes declarations in comments and raw text. *)
HTMLMetaCharset[text_String] := Catch[
	tokenize[StringTake[text, UpTo[1024]], metaToken];
	None,
	metaCharset
]
metaToken["start", "meta", attrs_, _] := Module[{charset, content},
	charset = Lookup[attrs, "charset", ""];
	If[charset === "" && ToLowerCase[Lookup[attrs, "http-equiv", ""]] === "content-type",
		content = Lookup[attrs, "content", ""];
		charset = First[StringCases[content,
			RegularExpression["(?i)(?:^|[;\\s])charset\\s*=\\s*['\"]?([^;'\\s\"]+)"] -> "$1", 1], ""]
	];
	If[charset =!= "", Throw[ToLowerCase[charset], metaCharset]]
]
metaToken[_, ___] := Null

End[]
EndPackage[]
