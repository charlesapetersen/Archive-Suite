#!/usr/bin/env python3
import json
import unittest

import numpy as np
from PIL import Image, ImageDraw

from note_link_exact_replay import transformed, xywh, xyxy
from note_link_strip_choices import components, parse_choices, unresolved_hints, verify_pixel_box
from note_link_strip_compare import col_regions, strip_to_evidence


class StripGeometry(unittest.TestCase):
    def test_ink_component_pixel_bounds_serialize_in_a_receipt(self):
        ink = np.zeros((12, 10), dtype=bool)
        ink[3:7, 4:6] = True
        self.assertEqual(json.dumps(list(components(ink))), "[[4, 3, 6, 7]]")

    def test_gutter_is_excluded_only_when_separators_recur(self):
        lines = [[x, y, x+.35, y+.02] for x in (.05, .6) for y in (.2, .26, .32)]
        regions = col_regions(lines)
        self.assertEqual(len(regions), 2)
        self.assertLess(regions[0][1], .5)
        self.assertGreater(regions[1][0], .5)
        self.assertEqual(col_regions(lines[:4]), [(0, 1)])

    def test_integer_crop_and_rotated_offset_pdf(self):
        strip = {"bounds":xywh([110, 250, 310, 330]), "scan_width":400, "scan_height":1000}
        box = strip_to_evidence([.2,.25,.3,.5], strip, [.1,.05,.9,.95])
        points = transformed(box, [0,620,410,0,13,21])
        for got, expected in zip(points, [133.13,269.0,140.51,293.8]):
            self.assertAlmostEqual(got, expected)

    def test_tiny_symbol_is_snapped_to_ink_but_blank_and_off_image_abstain(self):
        image = Image.new("L",(100,60),color=255)
        draw = ImageDraw.Draw(image)
        draw.rectangle((30,31,43,45),fill=0)
        draw.line((49,18,49,27),fill=0,width=2)
        draw.line((46,21,52,21),fill=0,width=2)
        strip = {"bounds":xywh([0,0,100,60]), "scan_width":100, "scan_height":60,
                 "lines":[{"text":"Synthetic host line","box":xywh([.1,.33,.8,.80])}]}
        sites, reason = verify_pixel_box("[46,18,53,28]", "†", strip, [0,0,1,1], image, (100,60))
        self.assertEqual(reason,"accepted")
        self.assertEqual(sites[0]["label"],"†")
        for got, expected in zip(xyxy(sites[0]["box"]), [.46,.3,.53,28/60]):
            self.assertAlmostEqual(got,expected)
        self.assertEqual(verify_pixel_box("[65,18,70,28]", "†", strip, [0,0,1,1], image, (100,60)),
                         ([], "ink_missing"))
        self.assertEqual(verify_pixel_box("[46,18,111,28]", "†", strip, [0,0,1,1], image, (100,60)),
                         ([], "schema"))

    def test_choices_abstain_on_repeated_duplicate_or_overlapping_targets(self):
        site = {"number":1,"box":xywh([.1,.1,.2,.2]),"label":None,"allowed":["1","2"]}
        same_ink = site | {"number":2}
        self.assertEqual(parse_choices('{"1":1,"2":2}', ["1","2"], [site,same_ink]), ([], "ambiguous"))
        self.assertEqual(parse_choices('{"1":1,"1":2}', ["1","2"], [site,same_ink]), ([], "schema"))
        self.assertEqual(parse_choices('{"1":"none"}', ["1"], [site]), ([], "none"))
        self.assertEqual(parse_choices('{"1":1}', ["1"], [site], capped=True), ([], "token_budget"))

    def test_linked_label_in_one_column_keeps_same_label_on_the_other_eligible(self):
        left = {"label":"1", "box":xywh([.3,.2,.31,.21])}
        right = {"label":"1", "box":xywh([.8,.2,.81,.21])}
        lines = [{"text":"Synthetic column", "box":xywh([x,y,x+.35,y+.02])}
                 for x in (.05,.6) for y in (.2,.3,.4)]
        page = {"index":0, "transform":[500,0,0,-700,0,700], "lines":lines, "markers":[left]}
        click = transformed(xyxy(left["box"]), page["transform"])
        pending = unresolved_hints([{"index":0,"labels":["1"]}], {0:[left,right]},
                                   {"pages":[page]}, [{"page":0,"rect":click}])
        self.assertEqual(pending, {0:[right]})


if __name__ == "__main__":
    unittest.main()
