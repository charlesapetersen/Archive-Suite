"""Guard N36's folio boundaries and diplomatic reading."""
import unittest
from xml.etree import ElementTree as ET

import n36_argenteus as source


class ArgenteusTests(unittest.TestCase):
    def test_manuscript_parts_join_within_but_not_across_folios(self):
        document = ET.fromstring('''
          <TEI xmlns="http://www.tei-c.org/ns/1.0">
            <facsimile>
              <surface xml:id="r"><graphic url="r.jpg" /></surface>
              <surface xml:id="v"><graphic url="v.jpg" /></surface>
            </facsimile>
            <text><body><ab>
              <pb n="1r" facs="#r" /><lb />
              <w><seg corresp="second" xml:id="first">liu<seg type="corresp-text">teiþ</seg></seg></w>
              <lb />
              <w><seg corresp="first" xml:id="second">teiþ<seg type="corresp-text">liu</seg></seg></w>
              <pc>·</pc><w><choice><abbr><g ref="#word" /></abbr><expan>fraujin</expan></choice></w>
              <label><w>margin</w></label><w><del>air</del><supplied>af</supplied>ak</w>
              <w><seg corresp="fourth" xml:id="third">and</seg></w>
              <fw type="footer"><table><row><w>canon</w></row></table></fw>
              <pb n="1v" facs="#v" /><lb />
              <w><seg corresp="third" xml:id="fourth">wairþja</seg></w>
              <w>{g.i}Þata</w><w>jah0</w>
            </ab></body></text>
          </TEI>''')
        recto, verso = source.pages_for_gospel(document, {'word': 'f͞i͞n'})
        self.assertEqual(recto['tokens'], ['liuteiþ·', 'fin', 'ak', 'and'])
        self.assertEqual((verso['folio'], verso['facs'], verso['tokens']), ('1v', 'v.jpg', ['wairþja', 'þata', 'jah']))
        self.assertEqual('aþƕo'.translate(source.TO_GOTHIC), '𐌰𐌸𐍈𐍉')
