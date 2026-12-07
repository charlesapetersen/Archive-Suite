import unittest

from n7_meiji import main_text


class MeijiTextTests(unittest.TestCase):
    def test_preserves_main_text_and_split_dates(self):
        source = (
            '【右丁】\n　醫（イ｜クスシ）／師へ《割書：明治十年｜九月二十日》\n'
            '【左丁】　\n《題：ち》　ちら〳〵《振り仮名：虎列刺｜コレラ》'
            '(本文)〖翻刻者の注〗#1\n'
        )
        self.assertEqual(main_text(source, 'fixture'), '醫師へ明治十年九月二十日\nちちら〳〵虎列刺(本文)\n')

    def test_refuses_unhandled_markup(self):
        with self.assertRaisesRegex(ValueError, 'unhandled publication markup'):
            main_text('本文《別記：ほかの文字》', 'fixture')


if __name__ == '__main__':
    unittest.main()
