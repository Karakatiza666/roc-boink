; core TextRaster on DVUI (tests/dvui/apps/text_raster.roc): a sheet with the kerning of pairs, and
; what is refused. It needs FreeType, HarfBuzz, fontconfig, cairo and the DejaVu fonts.
(test "TextRaster: a sheet, the kerning of its pairs and of its words, and what is refused"
  (setup
    (app "tests/dvui/apps/text_raster.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (click (css "#draw"))
    (until 30000 (expect-text (css "#log") "glyphs 8, boxes yes, pixels yes, height yes, closer yes, oo yes, words yes, space yes"))
    (click (css "#bad"))
    (until 30000 (expect-text (css "#log") "family invalid, px invalid, large invalid"))
    (expect-law)))
