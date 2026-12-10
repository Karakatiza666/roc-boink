app [main!] { pf: platform "../main.roc" }

# The boink command (TL1). Talon builds this app with `roc build --opt`; the platform's host
# is boink, so the executable is boink. This app adds nothing.

main! : {} => {}
main! = |{}| {}
