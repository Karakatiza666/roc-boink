# SYNTAX TEST "source.roc.boink" "Roc"
app [main!] { pf: platform "https://example.org/p.tar.zst", json: "https://x" }
#<--- keyword.other.header.roc
#                 ^^^^^^^^ variable.other.readwrite.roc
#                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ string.quoted.double.roc
import pf.Stdout exposing [line!]
#<------ keyword.control.import.roc
#                ^^^^^^^^ keyword.control.import.roc
#         ^^^^^^ entity.name.type.roc
Name := [A, B(Str)]
#<---- entity.name.type.declaration.roc
#    ^^ keyword.operator.type.roc
#           ^ entity.name.type.tag.roc
Box(a) : [Full(a), Empty, ..]
#<--- entity.name.type.declaration.roc
#   ^ variable.other.type.roc
#                         ^^ keyword.operator.range.roc
show : a -> Str where [a.to_str : a -> Str]
#<---- entity.name.function.roc
#               ^^^^^ keyword.control.roc
#                        ^^^^^^ variable.other.property.roc
launch! : Str => {}
#<------- entity.name.function.roc
#             ^^ keyword.operator.arrow.roc
## docs for f
#  ^^^^ comment.line.number-sign.documentation.roc
f = |a, { x, y }, [first, .. as rest]| a + x * y - 1 // 2 % 3
#<- entity.name.function.roc
#       ^^^ meta.function.lambda.roc
#                  ^^^^^ meta.function.lambda.roc variable.parameter.roc
#                            ^^ meta.function.lambda.roc keyword.control.roc
#                                        ^ keyword.operator.arithmetic.roc
#                                                    ^^ keyword.operator.arithmetic.roc
#                                                         ^ keyword.operator.arithmetic.roc
thunk = || 42
#<----- entity.name.function.roc
#          ^^ constant.numeric.decimal.roc
n = 0x1F + 0b1010 + 0o17 + 1_000 + 3.14 + 2e10 + 5.U64 + 1.5.F32 + 7.Dec
#   ^^^^ constant.numeric.hex.roc
#          ^^^^^^ constant.numeric.binary.roc
#                   ^^^^ constant.numeric.octal.roc
#                          ^^^^^ constant.numeric.decimal.roc
#                                  ^^^^ constant.numeric.decimal.roc
#                                         ^^^^ constant.numeric.decimal.roc
#                                                ^^^^^ constant.numeric.decimal.roc
#                                                        ^^^^^^^ constant.numeric.decimal.roc
#                                                                  ^^^^^ constant.numeric.decimal.roc
s = "hi ${name.to_upper()} \"q\" \n ${ { a: "}" }.a } end"
#   ^^^ string.quoted.double.roc
#       ^^ meta.interpolation.roc punctuation.section.interpolation.begin.roc
#              ^^^^^^^^ meta.interpolation.roc entity.name.function.method.roc
#                          ^^ string.quoted.double.roc constant.character.escape.roc
#                                ^^ constant.character.escape.roc
#                                        ^^ meta.interpolation.roc meta.braces.roc
#                                           ^^^ meta.interpolation.roc string.quoted.double.roc
#                                                     ^^^ string.quoted.double.roc
#                                                     ^^^^ - meta.interpolation.roc
m = \\first line of text
#   ^^^^^^^ string.quoted.other.multiline.roc
t = (1, "a")
r = t.0 + rec.name + rec.?opt + rec.len()
#     ^ variable.other.property.tuple.roc
#             ^^^^ variable.other.property.roc
#                         ^^^ variable.other.property.roc
#                        ^ keyword.operator.optional.roc
#                                   ^^^ entity.name.function.method.roc
r2 = { ..rec, y: 3 }
#      ^^ keyword.operator.range.roc
#             ^ meta.object-literal.key.roc
rs = 1..<5 + 1..=5
#     ^^^ keyword.operator.range.roc
#             ^^^ keyword.operator.range.roc
v = x |> f(y) ?? d
#     ^^ keyword.operator.pipe.roc
#        ^ entity.name.function.call.roc
#             ^^ keyword.operator.default.roc
w = Str.concat("a", "b")? == !flag and ok or fine
#   ^^^ entity.name.type.module.roc
#       ^^^^^^ entity.name.function.method.roc
#                       ^ keyword.operator.default.roc
#                         ^^ keyword.operator.comparison.roc
#                            ^ keyword.operator.logical.roc
#                                  ^^^ keyword.operator.logical.roc
#                                         ^^ keyword.operator.logical.roc
ok = Bool.True and True and Bool.False
#         ^^^^ constant.language.boolean.roc
#                  ^^^^ constant.language.boolean.roc
var $count = 0
#<--- storage.modifier.roc
#   ^^^^^^ variable.other.mutable.roc
for item in items { $count = $count + 1 }
#<--- keyword.control.roc
#        ^^ keyword.control.roc
while $count < 10 { echo!("x") ; break }
#<----- keyword.control.roc
#                   ^^^^^ entity.name.function.call.roc
#                                ^^^^^ keyword.control.roc
expect add(1, 2) == 3
#<------ keyword.control.roc
x = if a == 1 "one" else crash "no"
#   ^^ keyword.control.roc
#                   ^^^^ keyword.control.roc
#                        ^^^^^ keyword.control.roc
y = when_ok(|v| v.len() > 0, |_| x != 1 and !y)
#   ^^^^^^^ entity.name.function.call.roc
#            ^ meta.function.lambda.roc variable.parameter.roc
#                             ^^ meta.function.lambda.roc
#                       ^ keyword.operator.comparison.roc
#                                  ^^ keyword.operator.comparison.roc
z = 'a'
#   ^^^ string.quoted.single.roc

import /lib/misc/Badge as MiscBadge
#<------ keyword.control.import.roc
#      ^^^^^^^^^^^^^^^ string.unquoted.path.import.roc
#                      ^^ keyword.control.roc
#                         ^^^^^^^^^ entity.name.type.tag.roc

import ../ui/Card
#      ^^^^^^^^^^ string.unquoted.path.import.roc
