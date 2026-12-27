#!/usr/bin/env wolframscript
(* Runner for Tests/*.wlt - loads the paclet, runs each suite, prints a
   per-file + overall summary, exits 0 / 1 based on outcome. *)

(* Two headless-only hazards this guards against:
   1. TestReport's live progress panel never finalizes under a headless
      `wl -f` run - it re-prints "Evaluating tests (N) / Elapsed time" forever.
      $ProgressReporting=False makes the run silent until the summary.
   2. A single aggregate TestReport over ALL files WEDGES (0% CPU, killed at
      ~11 min) when one test calls Abort[] - the Stress "500 unclosed braces"
      case does. Running each file in its OWN TimeConstrained[TestReport[...]]
      isolates that abort so the rest of the suite still completes. *)
$ProgressReporting = False

(* on a machine other work shares, WOLFRAM_THREADS caps the threads of the kernel's parallel
   numerics, which a test's packed arithmetic would otherwise spread over every core *)
With[{threads = Interpreter["Integer"][Replace[Environment["WOLFRAM_THREADS"], Except[_String] -> ""]]},
    If[ IntegerQ[threads] && threads > 0, SetSystemOptions["ParallelOptions" -> "ParallelThreadNumber" -> threads]]
]

dir = DirectoryName[$InputFileName]
PacletDirectoryLoad[FileNameJoin[{dir, "Parser"}]]
Needs["Wolfram`Parser`"]

files = Sort @ FileNames["*.wlt", FileNameJoin[{dir, "Parser", "Tests"}], Infinity]
(* A guard against a hang, not a measure: a machine without the reader's compiled code compiles it in the first
   file that uses it, which takes minutes. A test that runs when the limit is reached takes the abort for its own
   result, Hold[Abort[]], and the file goes on. TPTP, EBNF and a SemanticNumber test of Parser need the internet. *)
perFileTimeout = 900

totalPass = 0
totalFail = 0

Scan[
    Function[f,
        Module[{rep, p, fl, seconds},
            {seconds, rep} = AbsoluteTiming[TimeConstrained[TestReport[f], perFileTimeout, $TimedOut]];
            If[rep === $TimedOut,
                totalFail += 1;
                Print["  ", FileBaseName[f], ": *** TIMED OUT (>", perFileTimeout, "s) ***"]
                ,
                p = Length @ rep["TestsSucceededIndices"];
                fl = Length @ rep["TestsFailedIndices"];
                totalPass += p;
                totalFail += fl;
                Print["  ", FileBaseName[f], ": ", p, " / ", p + fl, If[fl > 0, "  (FAIL)", ""], "  ", Round[seconds], " s"];
                If[fl > 0,
                    Scan[
                        Function[idx,
                            Block[{r = rep["TestResults"][idx]},
                                Print["    FAILED: ", r["TestID"]];
                                Print["      expected: ", r["ExpectedOutput"]];
                                Print["      actual:   ", r["ActualOutput"]]
                            ]
                        ],
                        rep["TestsFailedIndices"]
                    ]
                ]
            ]
        ]
    ],
    files
]

Print[""]
Print["==== summary ====  ", totalPass, " / ", totalPass + totalFail, " pass"]
If[totalFail > 0, Exit[1], Exit[0]]
