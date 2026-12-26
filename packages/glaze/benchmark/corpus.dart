/// Source chunks that the benchmarks repeat into their workloads.
library;

/// The first [lines] lines of [chunk] repeated.
String repeatToLines(String chunk, int lines) {
  final chunkLines = '\n'.allMatches(chunk).length;
  final repeats = (lines + chunkLines - 1) ~/ chunkLines;
  final buf = StringBuffer();
  for (var i = 0; i < repeats; i++) {
    buf.write(chunk);
  }
  final all = buf.toString().split('\n');
  return all.take(lines).join('\n');
}

/// GraphQL.
const graphqlChunk = '''
type Item implements Node {
  id: ID!
  title: String @deprecated(reason: "no")
  tags(first: Int = 10): [String!]!
}

''';

/// Makefile.
const makeChunk = r'''
build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c $< -o $@

FLAGS := -O2 -Wall
''';

/// Dart.
const dartChunk = r'''
/// Computes a rolling hash over [data] with zero allocations.
final class DemoService {
  /// Creates a service with [limit].
  const DemoService(this.limit);

  /// Maximum entries retained.
  final int limit;

  int compute(List<int> data) {
    var acc = 0;
    for (var i = 0; i < data.length; i++) {
      final value = data[i] + 1_000;
      acc = (acc * 31 + value) & 0x3FFFFFFF;
    }
    return acc;
  }

  String describe(String name) => 'service=$name limit=${limit * 2}';
}
''';

/// TypeScript with JSX.
const tsChunk = r'''
/** Formats a user badge for the UI. */
export interface UserBadgeProps {
  readonly id: number;
  readonly label: string;
}

export const UserBadge = ({ id, label }: UserBadgeProps) => {
  const slug = label.replace(/[\s_]+/g, '-');
  return <div data-id={id} className="badge">{`${slug}:${id}`}</div>;
};
''';

/// JSON.
const jsonChunk = r'''
{
  "name": "glaze-package",
  "version": "1.0.0",
  "metrics": {"lines": 12000, "ratio": 0.985, "hex": 0xFF},
  "flags": [true, false, null, "escaped\nvalue\u0041"]
}
''';

/// Markdown with fences.
const mdChunk = '''
# Section Header

Some **bold** and *italic* prose with `inline code` and <https://example.com>.

```dart
final x = 42;
/// Embedded Dart doc comment
int add(int a, int b) => a + b;
```

```json
{"ok": true, "count": 123}
```
''';

/// Python.
const pyChunk = '''
from dataclasses import dataclass

@dataclass
class UserRecord:
    """Represents a user record."""
    user_id: int
    name: str

def format_user(record: UserRecord, active: bool = True) -> str:
    tag = "on" if active else "off"
    return f"{record.user_id}:{record.name}:{tag}"
''';

/// Rust.
const rustChunk = '''
/// Computes the next hash bucket for `key`.
pub fn hash_bucket(key: u64, capacity: usize) -> usize {
    let mixed = key.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    (mixed as usize) % capacity.max(1)
}

pub struct Bucket<T> {
    pub items: Vec<T>,
}
''';

/// HTML.
const htmlChunk = '''
<section class="card" data-id="42">
  <h2 class="title">Summary</h2>
  <p>Render <a href="https://example.com" class="link">fast code</a> cleanly.</p>
  <div class="badge" data-state="ok">ready</div>
</section>
''';

/// CSS.
const cssChunk = '''
/* Card layout. */
@media (min-width: 640px) {
  .card > h2::after {
    content: "new";
    color: #3a7bd5;
    margin: 0 0 1.5rem -4px;
    width: calc(100% - 2em) !important;
  }
}

:root { --gap: 8px; }
''';

/// Solidity.
const solidityChunk = '''
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title A vault
/** @dev More. */
contract Vault is ERC20, Ownable {
    using SafeERC20 for IERC20;

    mapping(address => uint256) public balances;
    bytes32 private constant SALT = keccak256(unicode"héllo");
    bytes data = hex"deadbeef";

    event Deposit(address indexed from, uint256 amount);
    error TooSmall(uint256 min);

    modifier onlyHolder() { require(balances[msg.sender] > 0, 'no funds'); _; }

    constructor() ERC20("Vault", "VLT") Ownable(msg.sender) {}

    function deposit() external payable {
        if (msg.value < 1 ether) revert TooSmall(1_000 gwei);
        balances[msg.sender] += msg.value;
        emit Deposit(msg.sender, msg.value);
        Token t = new Token(address(this), block.timestamp + 2 days, 0xdEaD, 1e18);
        assembly { let x := sload(0x0) }
    }
}
''';

/// Julia.
const juliaChunk = r'''
#!/usr/bin/env julia
#= outer #= inner =#
still comment =#
module Shapes
using LinearAlgebra: norm
export Circle, area!

"""
Docstring with $x and `code`.
"""
abstract type Shape end
struct Circle{T<:Real} <: Shape
    r::T
end
const UNIT = Circle(1.0)
area(c::Circle) = π * c.r^2
function area!(out, shapes; scale=2im)
    for (i, s) in enumerate(shapes)
        out[i] = area(s) * scale
    end
    A = out'; b = A' * A'
    c = 'a'; d = '\n'; e = ['x':'z'; 'q']
    @printf("total %.2f: %s $(sum(out) + length("a)")) %d\n", out[end])
    r = r"\d+"i; w = raw"c:\n $x"; v = v"1.2.3"
    run(`echo $b $(UNIT.r)`)
    x != 0x1F && y ≤ 1_000 && return :done
    Dict(:a => nothing, :b => [1:end], c => x ? y : z)
    sum.(out) .|> sqrt, 2x, 1.5e-3, 1f0, α′ + ∇f(x)
end
end # module
''';

/// Clojure.
const clojureChunk = r'''
(ns my.app.core
  "Docs over
  two lines with \" quote."
  (:require [clojure.string :as str]
            [my.db :refer [query]]))

;; A comment
(def ^:private limit 0xFF)
(def chars [\a \newline \u0041 \( \" \;])
(def re #"\d+\.\d*")

(defrecord User [id name])

(defn greet
  "Says hi."
  [{:keys [::user/name] :as u} & more]
  (let [s (str/join ", " more)
        n (count s)]
    (when-not (nil? name)
      (println "hi" name (.toUpperCase s) (String/valueOf 1/2) -3.5M))
    #_(println "gone"
        {:a [1 2 ";)"]})
    #_ :x
    (map #(inc %1) `(a ~b ~@c))
    @state #'greet '(1 2) ##Inf #{1} #inst "2026" #?(:clj 1 :cljs 2)
    (-> s str/trim (.length))
    [true false nil]))
''';

/// Erlang.
const erlangChunk = r'''
%%% @author me
%%% Module text.
-module(shapes).
-behaviour(gen_server).
-export([start_link/0, area/1]).
-include_lib("kernel/include/logger.hrl").
-define(SIZE, 16#FF).
-record(circle, {r = 1.0 :: float()}).
-moduledoc """
Docs with "quotes".
""".

%% @doc Computes the area.
%% Over two lines.
-spec area(#circle{}) -> float().
area(#circle{r = R}) when R > 0 ->
    math:pi() * R * R;   % trailing
area(_Other) ->
    erlang:error({badarg, ?MODULE, ?SIZE, 'Quoted Atom', $a, $\n, $%, $"}).

handle_call({get, Key}, _From, State = #{}) ->
    Value = maps:get(Key, State, undefined),
    Bin = <<"bin", Value:8/unsigned>>,
    Fun = fun lists:reverse/1,
    F2 = fun(X) when is_atom(X) andalso X =/= ok -> X end,
    io:format("~p ~s~n", [Bin, State#circle.r]),
    Text = """
    hello "world"
    """,
    {reply, ok, State}.
''';

/// LaTeX.
const latexChunk = r'''
\documentclass[11pt,a4paper]{article}
\usepackage{amsmath,graphicx}
% A comment with 50% in it.
\newcommand{\R}{\mathbb{R}}

\begin{document}
\section{Areas of \emph{plane} shapes}\label{sec:areas}
The area of a circle with radius $r$ is $\pi r^2$, see~\cite{euclid} and
Section~\ref{sec:areas}. It costs 5\% more than $$ A = a \times b $$ here.

\begin{equation*}
  A = \int_0^r 2 \pi x \, dx = \frac{\pi r^2}{1} \text{ for all } r \in \R
\end{equation*}

\begin{itemize}
  \item[first] The \textbf{first} item with \verb|a$b%c| in it.
  \item The second item, \url{https://example.com/a%20b}.
\end{itemize}

\begin{lstlisting}[language=Python]
def area(r):  # not LaTeX: $ % \foo
    return 3.14 * r * r
\end{lstlisting}

\begin{figure}[ht]
  \includegraphics[width=0.8\textwidth]{figures/circle}
  \caption{A circle.}
\end{figure}
\end{document}
''';

/// nginx.
const nginxChunk = r'''
# The main server.
user www-data;
worker_processes auto;

events {
    worker_connections 1024;
}

http {
    log_format main '$remote_addr - $remote_user [$time_local] '
                    '"$request" $status $body_bytes_sent';
    client_max_body_size 10m;
    keepalive_timeout 65s;
    gzip on;

    upstream backend {
        server 127.0.0.1:8080 weight=5;
        server unix:/run/app.sock backup;
    }

    server {
        listen 443 ssl;
        server_name example.com ~^(?<sub>.+)\.example\.org$;
        root /var/www/html;

        location = /health { return 204; }
        location ~* \.(png|jpg|css|js)$ {
            expires 30d;
            access_log off;
        }
        location / {
            if ($http_user_agent ~* (bot|crawler)) {
                return 403;
            }
            proxy_set_header Host $host;
            proxy_pass http://${backend}$request_uri;
        }
        location /lua {
            content_by_lua_block {
                local name = ngx.var.arg_name or "world" -- default }
                ngx.say("hello {", name, "}")
            }
        }
    }
}
''';

/// Batch.
const batchChunk = r'''
@echo off
setlocal EnableDelayedExpansion
rem Build the project and copy the output.
:: Usage: build.bat [config]

set "CONFIG=%~1"
if "%CONFIG%"=="" set CONFIG=Release
set "OUT=%~dp0out\%CONFIG%"
set /a COUNT=0

if not exist "%OUT%" mkdir "%OUT%" >nul 2>&1
for /f "tokens=1,2 delims== " %%a in ('type settings.ini') do (
    set "KEY_%%a=%%b"
    set /a COUNT+=1
)
for %%f in (src\*.c) do call :compile "%%~nxf"
echo Compiled !COUNT! files to %OUT% ^
  and more

if errorlevel 1 (
    echo Build failed with %errorlevel% 1>&2
    exit /b 1
) else (
    goto :done
)

:compile
cl /nologo /c "src\%~1" /Fo"%OUT%\%~n1.obj" || exit /b 1
exit /b 0

:done
endlocal
''';

/// Mermaid sequenceDiagram.
const mermaidChunk = '''
sequenceDiagram
  actor User
  participant API as Checkout API
  User->>+API: Send order #35;42<br/>now
  API-->>-User: 200 OK %% done
  loop Retry
    API->>API: Check status
  end
''';

/// Typst.
const typstChunk = r'''
= Section Heading
#let title = "glaze"
#set text(size: 12pt)
Some *bold* and _italic_ prose with $a_1 + b_1$ and @knuth.
''';

/// CSV.
const csvChunk = '''
1,"Ada Lovelace",99.5,active,eng,2026-01-01,admin,true
2,"Grace Hopper",100.0,active,core,2026-01-02,lead,true
''';

/// Jinja.
const jinjaChunk = '''
<div class="card">
  {% if user.active %}
    <span>{{ user.name | upper }}</span>
  {% endif %}
</div>
''';
