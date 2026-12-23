# Lexer compatibility

Generated for Rouge 5.1.0: three source variants, 50 deterministic edits each, and 36 distant-closure probes per lexer.

| Lexer | Strategy | Passing checks | First failure |
|---|---|---:|---|
| `abap` | `incremental` | 189/189 |  |
| `actionscript` | `window` | 167/189 | token_mismatch |
| `ada` | `incremental` | 189/189 |  |
| `addmusick` | `window` | 184/189 | token_mismatch |
| `apache` | `window` | 188/189 | nonlocal_token |
| `apex` | `window` | 187/189 | nonlocal_token |
| `apiblueprint` | `window` | 126/189 | token_mismatch |
| `apple_script` | `window` | 181/189 | token_mismatch |
| `armasm` | `incremental` | 189/189 |  |
| `augeas` | `incremental` | 189/189 |  |
| `awk` | `window` | 185/189 | nonlocal_token |
| `batchfile` | `incremental` | 189/189 |  |
| `bbcbasic` | `window` | 184/189 | token_mismatch |
| `bibtex` | `incremental` | 189/189 |  |
| `bicep` | `window` | 171/189 | token_mismatch |
| `biml` | `incremental` | 189/189 |  |
| `bpf` | `incremental` | 189/189 |  |
| `brainfuck` | `incremental` | 189/189 |  |
| `brightscript` | `incremental` | 189/189 |  |
| `bsl` | `incremental` | 189/189 |  |
| `c` | `window` | 182/189 | token_mismatch |
| `ceylon` | `window` | 182/189 | token_mismatch |
| `cfscript` | `window` | 175/189 | nonlocal_token |
| `cisco_ios` | `incremental` | 189/189 |  |
| `clean` | `incremental` | 189/189 |  |
| `clojure` | `window` | 184/189 | token_mismatch |
| `cmake` | `incremental` | 189/189 |  |
| `cmhg` | `window` | 183/189 | token_mismatch |
| `cobol` | `incremental` | 189/189 |  |
| `codeowners` | `window` | 187/189 | nonlocal_token |
| `coffeescript` | `incremental` | 189/189 |  |
| `common_lisp` | `window` | 180/189 | token_mismatch |
| `conf` | `incremental` | 189/189 |  |
| `console` | `window` | 0/189 | Antares::UnsupportedLexerError |
| `cpp` | `window` | 185/189 | token_mismatch |
| `crystal` | `window` | 187/189 | nonlocal_token |
| `csharp` | `window` | 186/189 | token_mismatch |
| `css` | `window` | 159/189 | token_mismatch |
| `csvs` | `window` | 179/189 | token_mismatch |
| `cuda` | `window` | 179/189 | token_mismatch |
| `cypher` | `window` | 174/189 | token_mismatch |
| `cython` | `incremental` | 189/189 |  |
| `d` | `window` | 176/189 | token_mismatch |
| `dafny` | `incremental` | 189/189 |  |
| `dart` | `window` | 187/189 | nonlocal_token |
| `datastudio` | `window` | 187/189 | nonlocal_token |
| `diff` | `incremental` | 189/189 |  |
| `digdag` | `incremental` | 189/189 |  |
| `docker` | `incremental` | 189/189 |  |
| `dot` | `window` | 182/189 | token_mismatch |
| `dylan` | `window` | 185/189 | token_mismatch |
| `ecl` | `window` | 166/189 | token_mismatch |
| `eex` | `incremental` | 189/189 |  |
| `eiffel` | `incremental` | 189/189 |  |
| `elixir` | `window` | 187/189 | nonlocal_token |
| `elm` | `incremental` | 189/189 |  |
| `email` | `incremental` | 189/189 |  |
| `epp` | `incremental` | 189/189 |  |
| `erb` | `incremental` | 189/189 |  |
| `erlang` | `incremental` | 189/189 |  |
| `escape` | `window` | 0/189 | Antares::UnsupportedLexerError |
| `factor` | `window` | 184/189 | token_mismatch |
| `fluent` | `incremental` | 189/189 |  |
| `fortran` | `incremental` | 189/189 |  |
| `freefem` | `window` | 185/189 | token_mismatch |
| `fsharp` | `incremental` | 189/189 |  |
| `gdscript` | `incremental` | 189/189 |  |
| `ghc-cmm` | `window` | 182/189 | token_mismatch |
| `ghc-core` | `window` | 180/189 | token_mismatch |
| `gherkin` | `window` | 187/189 | nonlocal_token |
| `gjs` | `window` | 188/189 | nonlocal_token |
| `glsl` | `window` | 162/189 | token_mismatch |
| `go` | `window` | 184/189 | token_mismatch |
| `gradle` | `window` | 167/189 | token_mismatch |
| `graphql` | `window` | 187/189 | nonlocal_token |
| `groovy` | `window` | 177/189 | token_mismatch |
| `gts` | `window` | 188/189 | nonlocal_token |
| `hack` | `window` | 177/189 | nonlocal_token |
| `haml` | `incremental` | 189/189 |  |
| `handlebars` | `incremental` | 189/189 |  |
| `haskell` | `incremental` | 189/189 |  |
| `haxe` | `window` | 187/189 | nonlocal_token |
| `hcl` | `incremental` | 189/189 |  |
| `hlsl` | `window` | 186/189 | token_mismatch |
| `hocon` | `incremental` | 189/189 |  |
| `hql` | `incremental` | 189/189 |  |
| `html` | `incremental` | 189/189 |  |
| `http` | `incremental` | 189/189 |  |
| `hylang` | `window` | 185/189 | nonlocal_token |
| `idlang` | `incremental` | 189/189 |  |
| `idris` | `incremental` | 189/189 |  |
| `iecst` | `window` | 168/189 | token_mismatch |
| `igorpro` | `window` | 181/189 | nonlocal_token |
| `ini` | `incremental` | 189/189 |  |
| `io` | `window` | 181/189 | token_mismatch |
| `irb` | `window` | 0/189 | Antares::UnsupportedLexerError |
| `irb_output` | `window` | 187/189 | nonlocal_token |
| `isabelle` | `incremental` | 189/189 |  |
| `isbl` | `window` | 166/189 | token_mismatch |
| `j` | `incremental` | 189/189 |  |
| `janet` | `window` | 187/189 | nonlocal_token |
| `java` | `window` | 168/189 | token_mismatch |
| `javascript` | `window` | 188/189 | nonlocal_token |
| `jinja` | `incremental` | 189/189 |  |
| `jsl` | `incremental` | 189/189 |  |
| `json` | `incremental` | 189/189 |  |
| `json-doc` | `incremental` | 189/189 |  |
| `json5` | `window` | 187/189 | nonlocal_token |
| `jsonnet` | `window` | 183/189 | token_mismatch |
| `jsp` | `window` | 178/189 | token_mismatch |
| `jsx` | `window` | 182/189 | token_mismatch |
| `julia` | `incremental` | 189/189 |  |
| `kick_assembler` | `window` | 175/189 | token_mismatch |
| `kotlin` | `window` | 187/189 | nonlocal_token |
| `lasso` | `window` | 169/189 | token_mismatch |
| `lean` | `incremental` | 189/189 |  |
| `liquid` | `incremental` | 189/189 |  |
| `literate_coffeescript` | `incremental` | 189/189 |  |
| `literate_haskell` | `incremental` | 189/189 |  |
| `livescript` | `window` | 173/189 | token_mismatch |
| `llvm` | `window` | 175/189 | token_mismatch |
| `lua` | `window` | 187/189 | nonlocal_token |
| `lustre` | `window` | 185/189 | nonlocal_token |
| `lutin` | `window` | 172/189 | token_mismatch |
| `m68k` | `incremental` | 189/189 |  |
| `magik` | `incremental` | 189/189 |  |
| `make` | `window` | 180/189 | token_mismatch |
| `markdown` | `window` | 187/189 | nonlocal_token |
| `mason` | `window` | 188/189 | token_mismatch |
| `mathematica` | `window` | 184/189 | token_mismatch |
| `matlab` | `window` | 187/189 | nonlocal_token |
| `meson` | `incremental` | 189/189 |  |
| `minizinc` | `window` | 176/189 | token_mismatch |
| `mojo` | `incremental` | 189/189 |  |
| `moonscript` | `window` | 187/189 | nonlocal_token |
| `mosel` | `window` | 187/189 | nonlocal_token |
| `msgtrans` | `incremental` | 189/189 |  |
| `mxml` | `incremental` | 189/189 |  |
| `nasm` | `window` | 183/189 | nonlocal_token |
| `nesasm` | `incremental` | 189/189 |  |
| `nginx` | `incremental` | 189/189 |  |
| `nial` | `incremental` | 189/189 |  |
| `nim` | `incremental` | 189/189 |  |
| `nix` | `incremental` | 189/189 |  |
| `objective_c` | `window` | 187/189 | nonlocal_token |
| `objective_cpp` | `window` | 185/189 | token_mismatch |
| `ocaml` | `incremental` | 189/189 |  |
| `ocl` | `incremental` | 189/189 |  |
| `openedge` | `window` | 183/189 | nonlocal_token |
| `opentype_feature_file` | `incremental` | 189/189 |  |
| `p4` | `window` | 183/189 | nonlocal_token |
| `pascal` | `window` | 167/189 | token_mismatch |
| `pdf` | `incremental` | 189/189 |  |
| `perl` | `incremental` | 189/189 |  |
| `php` | `window` | 177/189 | nonlocal_token |
| `plaintext` | `window` | 0/189 | Antares::UnsupportedLexerError |
| `plist` | `window` | 163/189 | token_mismatch |
| `plsql` | `incremental` | 189/189 |  |
| `pony` | `window` | 170/189 | token_mismatch |
| `postscript` | `incremental` | 189/189 |  |
| `powershell` | `window` | 187/189 | nonlocal_token |
| `praat` | `window` | 182/189 | token_mismatch |
| `prolog` | `window` | 162/189 | token_mismatch |
| `prometheus` | `incremental` | 189/189 |  |
| `properties` | `incremental` | 189/189 |  |
| `protobuf` | `window` | 181/189 | token_mismatch |
| `puppet` | `window` | 181/189 | nonlocal_token |
| `python` | `incremental` | 189/189 |  |
| `q` | `incremental` | 189/189 |  |
| `qml` | `window` | 188/189 | nonlocal_token |
| `r` | `window` | 160/189 | token_mismatch |
| `racket` | `window` | 181/189 | token_mismatch |
| `reasonml` | `incremental` | 189/189 |  |
| `rego` | `window` | 185/189 | nonlocal_token |
| `rescript` | `incremental` | 189/189 |  |
| `rml` | `incremental` | 189/189 |  |
| `robot_framework` | `incremental` | 189/189 |  |
| `rocq` | `incremental` | 189/189 |  |
| `ruby` | `window` | 179/189 | nonlocal_token |
| `rust` | `incremental` | 189/189 |  |
| `sas` | `window` | 185/189 | token_mismatch |
| `sass` | `incremental` | 189/189 |  |
| `scala` | `window` | 181/189 | token_mismatch |
| `scheme` | `window` | 185/189 | nonlocal_token |
| `scss` | `window` | 187/189 | nonlocal_token |
| `sed` | `window` | 188/189 | token_mismatch |
| `shell` | `incremental` | 189/189 |  |
| `sieve` | `window` | 187/189 | nonlocal_token |
| `slice` | `window` | 187/189 | nonlocal_token |
| `slim` | `window` | 188/189 | nonlocal_token |
| `smalltalk` | `window` | 175/189 | token_mismatch |
| `smarty` | `incremental` | 189/189 |  |
| `sml` | `incremental` | 189/189 |  |
| `sparql` | `window` | 186/189 | nonlocal_token |
| `sqf` | `window` | 187/189 | nonlocal_token |
| `sql` | `incremental` | 189/189 |  |
| `ssh` | `incremental` | 189/189 |  |
| `stan` | `window` | 80/189 | token_mismatch |
| `stata` | `window` | 185/189 | token_mismatch |
| `supercollider` | `window` | 176/189 | token_mismatch |
| `svelte` | `incremental` | 189/189 |  |
| `swift` | `incremental` | 189/189 |  |
| `systemd` | `incremental` | 189/189 |  |
| `syzlang` | `window` | 183/189 | nonlocal_token |
| `syzprog` | `window` | 187/189 | nonlocal_token |
| `tap` | `incremental` | 189/189 |  |
| `tcl` | `window` | 187/189 | nonlocal_token |
| `terraform` | `incremental` | 189/189 |  |
| `tex` | `incremental` | 189/189 |  |
| `thrift` | `incremental` | 189/189 |  |
| `toml` | `incremental` | 189/189 |  |
| `tsx` | `window` | 187/189 | token_mismatch |
| `ttcn3` | `window` | 187/189 | nonlocal_token |
| `tulip` | `incremental` | 189/189 |  |
| `turtle` | `window` | 171/189 | token_mismatch |
| `twig` | `incremental` | 189/189 |  |
| `typescript` | `window` | 188/189 | nonlocal_token |
| `vala` | `window` | 187/189 | nonlocal_token |
| `vb` | `incremental` | 189/189 |  |
| `vcl` | `window` | 184/189 | token_mismatch |
| `velocity` | `window` | 180/189 | token_mismatch |
| `verilog` | `window` | 184/189 | token_mismatch |
| `veryl` | `window` | 175/189 | token_mismatch |
| `vhdl` | `window` | 168/189 | token_mismatch |
| `viml` | `incremental` | 189/189 |  |
| `vue` | `incremental` | 189/189 |  |
| `wollok` | `window` | 176/189 | token_mismatch |
| `xml` | `incremental` | 189/189 |  |
| `xojo` | `incremental` | 189/189 |  |
| `xpath` | `window` | 177/189 | nonlocal_token |
| `xquery` | `window` | 177/189 | nonlocal_token |
| `yaml` | `incremental` | 189/189 |  |
| `yang` | `window` | 177/189 | nonlocal_token |
| `zig` | `incremental` | 189/189 |  |
