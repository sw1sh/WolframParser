(* HTML tokenizer, symbolic XML projection and encoding declaration prescan. *)

htmlNamespaceRule = {"http://www.w3.org/2000/xmlns/", "xmlns"} -> "http://www.w3.org/1999/xhtml";
htmlDeclaration = XMLObject["Declaration"]["Version" -> "1.0", "Standalone" -> "yes"];

VerificationTest[
	HTMLRead["<!DOCTYPE html>\n<html lang=en><head><title> AoC &amp; Day 1 </title></head><body>\n" <>
		"<main><article class=\"day-desc\"><h2>--- Day 1: Example ---</h2>\n<p>Hello <em>world</em>.</p>\n" <>
		"<pre><code> a\n  b </code></pre></article></main>\n</body></html>"],
	XMLObject["Document"][{htmlDeclaration}, XMLElement["html", {"lang" -> "en", htmlNamespaceRule}, {
		XMLElement["head", {}, {XMLElement["title", {}, {" AoC & Day 1 "}]}],
		XMLElement["body", {}, {"\n", XMLElement["main", {}, {
			XMLElement["article", {"class" -> "day-desc"}, {
				XMLElement["h2", {}, {"--- Day 1: Example ---"}], "\n",
				XMLElement["p", {}, {"Hello ", XMLElement["em", {}, {"world"}], "."}], "\n",
				XMLElement["pre", {}, {XMLElement["code", {}, {" a\n  b "}]}]
			}]
		}], "\n"}]
	}], {}],
	TestID -> "html: complete Advent of Code-style document matches Wolfram 15"
]

VerificationTest[
	HTMLRead["<main><article class=day-desc> x </article></main>"][[2]],
	XMLElement["main", {htmlNamespaceRule}, {XMLElement["article", {"class" -> "day-desc"}, {" x "}]}],
	TestID -> "html: a lone HTML5 root matches Wolfram 15"
]

VerificationTest[
	HTMLRead["<P NAME=abc DISABLED TITLE='  a\n  b  ' A=1 a=2> x  <br/>\tY<p>z"][[2, 3, 1, 3]],
	{
		XMLElement["p", {"name" -> "abc", "disabled" -> "disabled", "title" -> "a b", "a" -> "2"},
			{" x  ", XMLElement["br", {"clear" -> "none"}, {}], "\tY"}],
		XMLElement["p", {}, {"z"}]
	},
	TestID -> "html: attribute forms, default attributes, implicit paragraph ends and whitespace"
]

VerificationTest[
	HTMLRead["<ul><li>one<ul><li>nested</ul><li>two</ul><dl><dt>term<dd>definition<dt>next</dl>"][[2, 3, 1, 3]],
	{
		XMLElement["ul", {}, {
			XMLElement["li", {}, {"one", XMLElement["ul", {}, {XMLElement["li", {}, {"nested"}]}]}],
			XMLElement["li", {}, {"two"}]
		}],
		XMLElement["dl", {}, {
			XMLElement["dt", {}, {"term"}], XMLElement["dd", {}, {"definition"}], XMLElement["dt", {}, {"next"}]
		}]
	},
	TestID -> "html: list item and description list end tags are implied in scope"
]

VerificationTest[
	HTMLRead["<table><tr><td>A<td>2<tr><th colspan=2>3</table><form><select><option selected>A<option value=b>B</select></form>"][[2, 3, 1, 3]],
	{
		XMLElement["table", {}, {
			XMLElement["tr", {}, {XMLElement["td", {"colspan" -> "1", "rowspan" -> "1"}, {"A"}],
				XMLElement["td", {"colspan" -> "1", "rowspan" -> "1"}, {"2"}]}],
			XMLElement["tr", {}, {XMLElement["th", {"colspan" -> "2", "rowspan" -> "1"}, {"3"}]}]
		}],
		XMLElement["form", {"enctype" -> "application/x-www-form-urlencoded", "method" -> "get"}, {
			XMLElement["select", {}, {XMLElement["option", {"selected" -> "selected"}, {"A"}],
				XMLElement["option", {"value" -> "b"}, {"B"}]}]
		}]
	},
	TestID -> "html: cells, rows and options close implicitly"
]

VerificationTest[
	HTMLRead["<head><script>if (a < b) s = '&amp;';</SCRIPT><style>x>&amp;</style><title>A <b>X</b>&amp;</title></head>" <>
		"<body><textarea>\nA <b>X</b>&amp;</textarea><pre>\r\nAbc  \nQ</pre></body>"][[2, 3]],
	{
		XMLElement["head", {}, {XMLElement["script", {}, {"if (a < b) s = '&amp;';"}],
			XMLElement["style", {}, {"x>&amp;"}], XMLElement["title", {}, {"A <b>X</b>&"}]}],
		XMLElement["body", {}, {XMLElement["textarea", {}, {"\nA <b>X</b>&"}], XMLElement["pre", {}, {"\nAbc  \nQ"}]}]
	},
	TestID -> "html: raw and RCDATA elements have distinct reference rules"
]

VerificationTest[
	HTMLRead["<p title='&amp=x &amp; &copy &copycat'>&amp; &nbsp; &#8212; &NotEqualTilde; &unknown; &amp= &#x80; " <>
		"&copycat &#0; &fjlig; &#x1f642; &Afr; &NewLine; &aacgr;</p>"][[2, 3, 1, 3, 1]],
	XMLElement["p", {"title" -> "&amp=x & \:00a9 &copycat"}, {
		"& \:00a0 \:2014 \:2242\:0338 &unknown; &= \:20ac \:00a9cat \:fffd fj \|01f642 \|01d504 \n &aacgr;"
	}],
	TestID -> "html: HTML5 named, legacy, invalid, Windows-1252 and supplementary references"
]

VerificationTest[
	HTMLRead["<!--before--><!DOCTYPE html><body><p>A<!--middle-->B<![CDATA[test]]>C</p></body></html><!--after-->",
		"PreserveComments" -> True, "PreserveDoctype" -> True],
	XMLObject["Document"][{htmlDeclaration, XMLObject["Comment"]["before"], XMLObject["Doctype"]["html"]},
		XMLElement["html", {htmlNamespaceRule}, {XMLElement["body", {}, {XMLElement["p", {},
			{"A", XMLObject["Comment"]["middle"], "B", XMLObject["Comment"]["[CDATA[test]]"], "C"}]}]}],
		{XMLObject["Comment"]["after"]}],
	TestID -> "html: optional comments, doctype and HTML CDATA as a comment"
]

VerificationTest[
	HTMLRead["<!--before--><!doctype html><p>A<!--middle-->B</p>"],
	XMLObject["Document"][{htmlDeclaration}, XMLElement["html", {htmlNamespaceRule}, {
		XMLElement["body", {}, {XMLElement["p", {}, {"AB"}]}]
	}], {}],
	TestID -> "html: W15 projection omits comments and doctype by default"
]

VerificationTest[
	HTMLRead["<b><i>x</b>y</i><div><span>q</div>r<br></br><p/>x<div/><custom-tag a=1 A=2>y"][[2, 3, 1, 3]],
	{
		XMLElement["b", {}, {XMLElement["i", {}, {"x"}]}], XMLElement["i", {}, {"y"}],
		XMLElement["div", {}, {XMLElement["span", {}, {"q"}]}], "r", XMLElement["br", {"clear" -> "none"}, {}],
		XMLElement["p", {}, {}], "x", XMLElement["div", {}, {}], XMLElement["custom-tag", {"a" -> "2"}, {"y"}]
	},
	TestID -> "html: malformed formatting and crossed closing tags match Wolfram 15"
]

VerificationTest[
	HTMLMetaCharset["<!-- <meta charset=wrong> --><script>\"<meta charset=wrong>\"</script><META CharSet=UTF-8>"],
	"utf-8",
	TestID -> "html: prescan ignores declarations in comments and scripts"
]

VerificationTest[
	HTMLMetaCharset["<meta content='text/html; charset=WINDOWS-1252' http-equiv=content-type>"],
	"windows-1252",
	TestID -> "html: prescan accepts an http-equiv declaration"
]

VerificationTest[
	HTMLMetaCharset[StringRepeat[" ", 1024] <> "<meta charset=utf-8>"],
	None,
	TestID -> "html: prescan is limited to the first 1024 bytes"
]

VerificationTest[
	HTMLRead["<body><p title='a<b'>before<<span>after</span></p>" <>
		"<script>var x='<p>';</script><!--><p>end</p></body>"][[2, 3, 1, 3]],
	{
		XMLElement["p", {"title" -> "a<b"}, {"before<", XMLElement["span", {}, {"after"}]}],
		XMLElement["script", {}, {"var x='<p>';"}],
		XMLElement["p", {}, {"end"}]
	},
	TestID -> "html: delimiter scanning across quoted attributes, raw text and malformed markup"
]
