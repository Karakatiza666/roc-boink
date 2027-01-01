/**
 * tree-sitter grammar for `.boink` templates, the template language of boink
 * (docs/TEMPLATES_DESIGN.md sections 4 and 5; zig/boink/src/parse.zig is the parser
 * this grammar follows).
 *
 *   <script lang="roc"> ... </script>      Roc (editors inject the Roc grammar)
 *   <script public lang="roc"> ... </script>
 *   <li class:done={todo.done} onclick|shape={|_| todos = todos.append(x)}>
 *   <p in:fade|always out:fly|global|always={{ y: 20 }}>   (modifiers: any number)
 *   {todo.title}                            a hole: a Roc expression
 *   {#if c} {:else if c2} {:else} {/if}
 *   {#each todos as todo, i (todo.id) select={sel}} {:else} {/each}
 *   {#each users as (id, u), i (id)} (a tuple or record pattern after `as`)
 *   {#each rows as row (row.id) select={sel}}  (options in any order; that each is there
 *                                              at most once is boink's check, EACH)
 *   {#each rows as row (row.id) lazy onrange={|r| shown = r}}   {#each rows as r (r.id) lazy={{ initial: 100 }}}
 *   {#key e as k} {/key}   {#snippet name(a, b)} {/snippet}
 *   {#match e} {:case Tag(a, b) if c} {:case A | B} {/match}
 *   {#await t key={k} delay={ms}} {:then v} {:catch e} {/await}   {#await t then v} {/await}
 *   {@const x = e}   {@render name(x)}   {@render Mod.view at path}   {@html e}
 *   {@load user, team}   {@load row = member(id)}   {#await user}
 *   {#render name(x)}{:else} fallback {/render}    an optional slot with a fallback
 *   <Counter bind:count={total} label="Total" />   a component
 *   <boink:port name="ping" on={|e| ...} />     a subscription
 *
 * Tags and block tags are flat siblings, not a tree: an element or a block
 * is its open tag, the nodes after it, and its close tag. That nesting is
 * boink's check (`boink lsp` reports `UNCLOSED TAG`, `BLOCK MISMATCH`, ...
 * with the messages of the design's section 7), not the grammar's, so a
 * template that is being typed, or that boink rejects, still parses with no
 * ERROR node and keeps its highlighting (the idea of rocstache's sections).
 *
 * A Roc expression is kept as a stream of tokens with balanced (), [] and
 * {} and Roc strings, so that it ends at the right `}`; its inside is the
 * Roc grammar's business (queries/injections.scm).
 */

const NAME = /[a-z_][A-Za-z0-9_]*!?/;
const ATTR_PART = /[^\s=<>"'{}\/:|]+/;

module.exports = grammar({
  name: 'boink',

  extras: $ => [/\s/],

  word: $ => $._word,

  rules: {
    document: $ => repeat($._node),

    _node: $ => choice(
      $.script_element,
      $.comment,
      $.start_tag,
      $.self_closing_tag,
      $.end_tag,
      $.text,
      $.entity,
      $.hole,
      $.if_start,
      $.else_tag,
      $.each_start,
      $.key_start,
      $.await_start,
      $.then_tag,
      $.catch_tag,
      $.snippet_start,
      $.match_start,
      $.case_tag,
      $.render_start,
      $.block_end,
      $.const_tag,
      $.render_tag,
      $.html_tag,
      $.load_tag,
    ),

    // ---- script blocks ----

    // `<script lang="roc">`, `<script public lang="roc">` (or `module`),
    // `<script lang="roc" component>`, `model="Name"`. Its text is raw Roc,
    // up to `</script>`.
    script_element: $ => seq(
      alias('<script', $.script_open),
      repeat($.attribute),
      '>',
      // The `import` lines at the top are nodes, so that a path is not highlighted as
      // operators. The Roc grammar gets the rest.
      repeat(choice($.import, $.roc_comment)),
      optional($.raw_text),
      alias('</script>', $.script_close),
    ),
    // `import /lib/ui/Card as Panel`, `import pf.Ctx exposing [x]`, `import "a.txt" as a : Str`.
    import: $ => seq(
      alias(token(prec(1, /import[ \t]+/)), 'import'),
      choice($.import_path, $.import_file),
      // On the line of the import only: a `_word` here would take the first name of the Roc below.
      optional(seq(alias(token.immediate(prec(1, /[ \t]+as[ \t]+/)), 'as'), alias(token.immediate(/[A-Za-z_]\w*/), $.identifier))),
      optional(alias(token.immediate(prec(1, /[ \t]*:[^\n<]*/)), $.import_type)),
      optional(seq(
        alias(token.immediate(prec(1, /[ \t]+exposing[ \t]*\[/)), 'exposing'),
        repeat(choice($._upper_or_word, ',', $.roc_comment)),
        ']',
      )),
    ),
    import_path: $ => token.immediate(/[^\s<"]+/),
    import_file: $ => token.immediate(/"[^"\n]*"/),
    _upper_or_word: $ => choice($._upper, $._word),
    roc_comment: $ => token(prec(1, /#[^\n]*/)),

    raw_text: $ => token(prec(-1, /([^<]|<[^\/]|<\/[^s]|<\/s[^c]|<\/sc[^r]|<\/scr[^i]|<\/scri[^p]|<\/scrip[^t])+/)),

    comment: $ => token(seq('<!--', /[^-]*-+([^->][^-]*-+)*/, '>')),

    // ---- tags ----

    start_tag: $ => seq('<', $._tag_name, repeat($.attribute), '>'),
    self_closing_tag: $ => seq('<', $._tag_name, repeat($.attribute), '/>'),
    end_tag: $ => seq('</', $._tag_name, '>'),

    _tag_name: $ => choice($.tag_name, $.component_name),
    // `li`, `svg`, `radio_group`, `boink:port`
    tag_name: $ => token.immediate(/[a-z][a-zA-Z0-9_-]*(:[a-z][a-zA-Z0-9_-]*)?/),
    // `Counter`: a component, the `.boink` (or `.roc`) module of that name
    component_name: $ => token.immediate(/[A-Z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)*/),

    // `a`, `a="text {e} text"`, `a=text`, `a={e}`, `bind:value={p}`,
    // `class:done={c}`, `style:color={e}`, `onclick={|e| stmts}`, `onkeydown|shape={|_| ...}`
    // `in:fly|global|always={...}` (a directive takes any number of modifiers; which
    // ones and their order are boink's check, gen.zig `checkMods`).
    // (a handler's `|e|` is part of its expression, a Roc token stream, here)
    attribute: $ => seq(
      choice(
        seq(
          field('name', $.attribute_name),
          optional(seq(token.immediate(':'), field('argument', alias(token.immediate(ATTR_PART), $.attribute_argument)))),
        ),
        seq(
          field('name', alias('class', $.attribute_name)),
          optional(seq(token.immediate(':'), field('argument', alias($._class_name, $.attribute_argument)))),
        ),
      ),
      repeat(seq(token.immediate('|'), field('modifier', alias(token.immediate(/[a-z]+/), $.modifier)))),
      optional(seq('=', field('value', choice(
        $.quoted_value,
        $.unquoted_value,
        $.hole,
      )))),
    ),
    attribute_name: $ => ATTR_PART,
    // The name after `class:` is a class name: it also takes `:` and `/`
    // (`md:hover:w-1/2`). `/>` is the longer token, so it ends the tag, as in boink.
    _class_name: $ => repeat1(choice(token.immediate(ATTR_PART), token.immediate(':'), token.immediate('/'))),
    quoted_value: $ => choice(
      seq('"', repeat(choice(alias(token.immediate(prec(1, /[^"{]+/)), $.attribute_text), $.hole)), '"'),
      seq("'", repeat(choice(alias(token.immediate(prec(1, /[^'{]+/)), $.attribute_text), $.hole)), "'"),
    ),
    unquoted_value: $ => /[^\s"'=<>`{}]+/,

    // ---- text ----

    // A `<` that cannot start a tag (`1 < 2`) is text here; boink rejects it
    // (`BARE <`: write `&lt;`), and the language server says so.
    text: $ => choice(token(prec(-1, choice(/[^<{&\s][^<{&]*/, '&'))), /<[^A-Za-z\/!]/),
    entity: $ => /&(#[0-9]+|#[xX][0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);/,

    // ---- holes and block tags ----

    hole: $ => seq('{', field('expression', $.expression), '}'),

    if_start: $ => seq('{#', token.immediate('if'), field('condition', $.expression), '}'),
    else_tag: $ => seq('{:', token.immediate('else'), optional(seq('if', field('condition', $.expression))), '}'),
    each_start: $ => seq(
      '{#', token.immediate('each'),
      field('source', $.expression),
      'as',
      field('item', choice($._binder, $.each_pattern)),
      optional(seq(',', field('index', $._binder))),
      optional(seq('(', field('key', $.expression), ')')),
      // The options after the key, in any order. A second `select=`, `lazy` or `onrange=` is
      // boink's error (EACH), not a syntax error, so it parses here.
      repeat(choice($._each_select, $._each_lazy, $._each_onrange)),
      '}',
    ),
    // IT1: a tuple or record pattern after `as` (`(id, u)`, `{ name, age }`), a Roc token
    // stream in brackets like an expression; boink checks that it cannot fail to match.
    each_pattern: $ => choice(
      seq('(', repeat($._roc_item), ')'),
      seq('{', repeat($._roc_item), '}'),
    ),
    _each_select: $ => seq('select', '=', '{', field('select', $.expression), '}'),
    // WN2: `lazy` (the bare word), `lazy={{ initial: 100 }}` (its options are one record, a Roc
    // brace group), and `onrange={|r| shown = r}` (a handler: its text is a Roc expression).
    _each_lazy: $ => seq('lazy', optional(seq('=', '{', field('lazy', $.expression), '}'))),
    _each_onrange: $ => seq('onrange', '=', '{', field('onrange', $.expression), '}'),
    key_start: $ => seq(
      '{#', token.immediate('key'),
      field('value', $.expression),
      optional(seq('as', field('name', $._binder))),
      '}',
    ),
    // `{#await task}`, `{#await task then v}`, with `key={e}` (AW3) and `delay={ms}` (RT14)
    // at the end, in any order.
    await_start: $ => seq(
      '{#', token.immediate('await'),
      field('task', $.expression),
      optional(seq('then', optional(field('value', $._binder)))),
      repeat(choice(
        seq('key', '=', '{', field('key', $.expression), '}'),
        seq('delay', '=', '{', field('delay', $.expression), '}'),
      )),
      '}',
    ),
    then_tag: $ => seq('{:', token.immediate('then'), optional(field('value', $._binder)), '}'),
    catch_tag: $ => seq('{:', token.immediate('catch'), optional(field('error', $._binder)), '}'),
    snippet_start: $ => seq(
      '{#', token.immediate('snippet'),
      field('name', $._binder),
      '(',
      optional(seq($.snippet_parameter, repeat(seq(',', $.snippet_parameter)), optional(','))),
      ')',
      '}',
    ),
    // TS1: `name` or `name : Type`; the type is Roc tokens up to the next comma outside brackets
    // (`List(a)`, `{ x : I64, y : I64 }`, `[A, B]` keep their commas inside their brackets).
    snippet_parameter: $ => seq(
      field('parameter', $._binder),
      optional(seq(':', field('type', $.snippet_type))),
    ),
    snippet_type: $ => repeat1($._type_item),
    _type_item: $ => choice(
      $._word,
      $._field,
      $._upper,
      $._number,
      $._operator,
      $._roc_string,
      $._roc_char,
      seq('(', repeat($._roc_item), ')'),
      seq('[', repeat($._roc_item), ']'),
      seq('{', repeat($._roc_item), '}'),
    ),
    // `{#match e}`, then `{:case P}` or `{:case P if c}`: P is a Roc pattern (a tag with
    // its arguments, `_`, or `A | B`), kept as a Roc token stream like an expression.
    match_start: $ => seq('{#', token.immediate('match'), field('value', $.expression), '}'),
    case_tag: $ => seq(
      '{:', token.immediate('case'),
      field('pattern', $.expression),
      optional(seq('if', field('guard', $.expression))),
      '}',
    ),
    // `{#render name(args)}{:else}fallback{/render}`: an optional slot, with the nodes to show when it is empty.
    render_start: $ => seq('{#', token.immediate('render'), field('target', $.expression), '}'),
    block_end: $ => seq('{/', field('name', alias(token.immediate(/[a-z]+/), $.block_name)), '}'),

    const_tag: $ => seq('{@', token.immediate('const'), field('name', $._binder), '=', field('value', $.expression), '}'),
    render_tag: $ => seq(
      '{@', token.immediate('render'),
      field('target', alias($._render_target, $.expression)),
      optional(seq('at', field('path', $.expression))),
      '}',
    ),
    // The target has its own item list: `at` ends it only here, so a handler that binds
    // a name `at` (`{|e| at = e.x}`) is not cut at the keyword in any other hole.
    _render_target: $ => repeat1($._roc_item),
    html_tag: $ => seq('{@', token.immediate('html'), field('value', $.expression), '}'),

    // `{@load user, team}`, `{@load row = member(id)}` (docs/LOAD_DESIGN.md 2.6): Roc tokens.
    load_tag: $ => seq('{@', token.immediate('load'), field('value', $.expression), '}'),

    // ---- Roc expressions ----

    // The text of one Roc expression or statement list, with its brackets
    // balanced. The Roc grammar is injected into it.
    expression: $ => repeat1($._roc_item),
    _roc_item: $ => choice(
      $._word,
      $._field,
      $._upper,
      $._number,
      $._operator,
      ',',
      $._roc_string,
      $._roc_char,
      seq('(', repeat($._roc_item), ')'),
      seq('[', repeat($._roc_item), ']'),
      seq('{', repeat($._roc_item), '}'),
    ),
    // A name a template binds (an item, an index, a constant, a snippet and its
    // parameters). Names inside an expression are the Roc grammar's.
    _binder: $ => alias($._word, $.identifier),
    _word: $ => NAME,
    // `.at`, `.as!`, `.then`: a field or method name with its dot is one token, so a
    // name that is also a template keyword (`at`, `as`, `then`, `key`, `select`,
    // `lazy`, `onrange`, `if`) does not end the expression: `ctx.at(hits).run!(go!)` is one
    // expression. Only a keyword with no dot before it (`{@render M.view at p}`) does.
    _field: $ => token(seq('.', NAME)),
    _upper: $ => /[A-Z][A-Za-z0-9_]*/,
    _number: $ => /[0-9][0-9A-Za-z_.]*/,
    _operator: $ => /[^\sA-Za-z0-9_(){}\[\],"']+/,
    _roc_string: $ => seq(
      '"',
      repeat(choice(
        token.immediate(prec(1, /[^"\\$]+/)),
        token.immediate(/\\./),
        token.immediate('$'),
        seq(token.immediate('${'), repeat($._roc_item), '}'),
      )),
      token.immediate('"'),
    ),
    _roc_char: $ => /'([^'\\]|\\.)+'/,
  },
});
