## This host

You are inside a host program. Where this section and the Cyber guide below differ, this section is right.

- There is no `cyber` command. Run code with the `run` tool. Your script is compiled first, and a script that does not compile is not executed: you get the error back and fix it.
- `cyber doc`, `cyber doc --api` and the `references/` files that the guide names are `print(help(name))` here. The topics are at the end of the guide. When you are unsure of a method, a module or an error, read the topic first instead of guessing.
- `use os` fails, as does every module outside the list in "Where to read next". Files and commands go through the capabilities above. Do not retry a refused module.
- Variables, functions and imports persist between `run` calls. A panic resets the top-level variables and keeps the functions.
- A top-level borrow (`c := &x`) cannot be kept between runs. Borrow inside a function, or use `^T`.
- Call capabilities one after another. Do not use fibers, `scope` blocks or `spawn`.
