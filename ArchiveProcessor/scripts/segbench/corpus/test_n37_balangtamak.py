"""Check the Balinese reference's leaf order and treatment of foliation."""
import unittest

from n37_balangtamak import PAGES, reference


def proofread(upper_label, lower_label, upper, lower):
    return (f'<noinclude><pagequality level="3" /></noinclude>[{upper_label}]<br>{upper}'
            f'<br>\n[{lower_label}]<br>{lower}<noinclude></noinclude>')


class TestBalangtamak(unittest.TestCase):
    upper_line = 'ᬓᬶᬩᬮᬂᬢᬫᬓ᭄᭞' * 6
    lower_line = 'ᬓᬤᬶᬫᬗᬸᬭᬸᬕᬶᬦ᭄᭟' * 6

    def test_body_keeps_side_order_and_drops_foliation(self):
        upper = '<br>'.join([f'᭑᭙᭞{self.upper_line}\u200c', *[self.upper_line] * 3])
        lower = '<br>'.join([self.lower_line] * 4)
        self.assertEqual(reference(proofread('᭑᭙ 19B', '᭒᭐ 20A', upper, lower), 20),
                         self.upper_line * 4 + '\n' + self.lower_line * 4 + '\n')

    def test_only_documented_editorial_side_typo_is_allowed(self):
        upper = '᭓᭔᭞<br>' + '<br>'.join([self.upper_line] * 4)
        lower = '<br>'.join([self.lower_line] * 4)
        source = proofread('᭓᭔ 34B', '᭓᭕ 35B', upper, lower)
        self.assertEqual(reference(source, 35), self.upper_line * 4 + '\n' + self.lower_line * 4 + '\n')
        with self.assertRaisesRegex(ValueError, 'unexpected side labels'):
            reference(source.replace('34B', '34A'), 35)

    def test_draw_has_forty_distinct_interior_photographs(self):
        self.assertEqual((PAGES[0], PAGES[-1], len(set(PAGES))), (3, 69, 40))
