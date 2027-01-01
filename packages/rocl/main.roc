## The `.rocl` format of Boink: one Roc expression per item, and the indentation says which item
## owns which.
##
## | Module | Use |
## |---|---|
## | `Doc` | reads a file, reads it again after an edit, and gives its items and errors |
## | `Lower` | gives the Roc module of a file, with a map back to the file |
## | `Tree`, `Diff`, `Fmt`, `Lint` | the logic of the program `rocl`: the owners, what changed between two files, the standard layout, and warnings |
## | `Project`, `Modules`, `Report` | what `roc check` needs for a file of an app, and its reports at the places of the file |
## | `Forms` | the areas of a map of `areas`, with the places of their numbers |
## | `Lex` | gives the tokens of a line, for the colors of an editor |
## | `Words` | gives the code of an item without its layout |
## | `Scan` | has the types of the parts of an item |
package [Diff, Doc, Fmt, Forms, Lex, Lint, Lower, Modules, Project, Report, Scan, Tree, Words] {}
