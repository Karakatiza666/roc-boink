## The `.rocl` format of Boink: one Roc expression per item, and the indentation says which item
## owns which.
##
## | Module | Use |
## |---|---|
## | `Doc` | reads a file, reads it again after an edit, and gives its items and errors |
## | `Lower` | gives the Roc module of a file, with a map back to the file |
## | `Lex` | gives the tokens of a line, for the colors of an editor |
## | `Scan` | has the types of the parts of an item |
package [Doc, Lex, Lower, Scan] {}
