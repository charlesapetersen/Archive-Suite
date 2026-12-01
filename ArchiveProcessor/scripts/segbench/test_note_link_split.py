import unittest
from pathlib import Path

from note_link_split import identities, page_source, require_train


class TrainSplitTests(unittest.TestCase):
    def setUp(self):
        self.reserve = {
            "attachment_key": "RESERVE1",
            "other_attachment_keys_in_same_work_family": ["RESERVE2"],
            "title": "A History of Trails: First Edition",
            "isbn": "0-306-40615-2",
            "doi": "https://doi.org/10.1234/trails",
            "sha256": "a" * 64,
        }
        self.blocked = identities(self.reserve)
        self.train = {
            "attachment_key": "TRAIN001",
            "title": "Gardens of the North",
            "sha256": "b" * 64,
            "split": "train",
            "family_review": "Matched source to independent bibliographic record.",
        }
        self.ref = {
            "attachment_key": self.train["attachment_key"],
            "source_sha256": self.train["sha256"],
            "pdf_page": 2,
        }
        self.checked = {"TRAIN001": (Path("gardens.pdf"), self.train)}

    def test_train_source_and_its_page(self):
        require_train(self.train, self.blocked)
        self.assertEqual(page_source(self.ref, self.checked), Path("gardens.pdf"))

    def test_renamed_identical_pdf(self):
        with self.assertRaisesRegex(ValueError, "sha256"):
            require_train({**self.train, "sha256": self.reserve["sha256"]}, self.blocked)

    def test_chapter_of_reserved_book(self):
        with self.assertRaisesRegex(ValueError, "title"):
            require_train({**self.train, "parent_title": "A history of trails"}, self.blocked)

    def test_other_edition_and_identifiers(self):
        for field, value, reason in (
            ("title", "A Hístory of Trails: Second Edition", "title"),
            ("isbn", "978-0-306-40615-7", "isbn"),
            ("doi", "DOI:10.1234/TRAILS", "doi"),
            ("attachment_aliases", ["RESERVE2"], "attachment"),
        ):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, reason):
                require_train({**self.train, field: value}, self.blocked)

    def test_holdout_and_missing_origin_on_derivatives(self):
        for ref in (
            {**self.ref, "attachment_key": "RESERVE1"},
            {**self.ref, "source_sha256": self.reserve["sha256"]},
            {**self.ref, "path": "arbitrary-crop.png"},
            {**self.ref, "pdf_page": True},
        ):
            with self.subTest(ref=ref), self.assertRaises(ValueError):
                page_source(ref, self.checked)

    def test_unreviewed_or_wrong_split(self):
        for changes in ({"family_review": ""}, {"split": "validation"}):
            with self.assertRaises(ValueError):
                require_train({**self.train, **changes}, self.blocked)


if __name__ == "__main__":
    unittest.main()
