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

    def test_optional_w52_fresh_test_holdout_is_enforced(self):
        import json, tempfile
        from note_link_split import HOLDOUTS, OPTIONAL_HOLDOUTS, reserved_identities

        class FakeLib:
            attachments = {"V1": [], "P1": [], "F1": [], "C1": [], "C2": [], "C3": [], "FR1": []}

            def resolve(self, key):
                return Path(f"{key}.pdf"), {
                    "attachment_key": key,
                    "attachment_aliases": [],
                    "title": f"Book {key}",
                    "parent_title": "",
                    "doi": "",
                    "isbn": "",
                    "kind": "book",
                }

        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            for name, keys in zip(HOLDOUTS, (("V1", "P1", "F1"), ("C1", "C2", "C3"))):
                (d / name).write_text(json.dumps({
                    "titles": [
                        {"attachment_key": keys[0], "role": "validation", "title": f"Book {keys[0]}", "sha256": "1" * 64},
                        {"attachment_key": keys[1], "role": "pilot_test", "title": f"Book {keys[1]}", "sha256": "2" * 64},
                        {"attachment_key": keys[2], "role": "final_joint_test", "title": f"Book {keys[2]}", "sha256": "3" * 64},
                    ]
                }))
            (d / OPTIONAL_HOLDOUTS[0]).write_text(json.dumps({
                "titles": [
                    {"attachment_key": "FR1", "role": "w52_fresh_test", "title": "Fresh Test Book", "sha256": "9" * 64},
                ]
            }))
            res = reserved_identities(d, FakeLib())
            with self.assertRaisesRegex(ValueError, "attachment"):
                require_train({**self.train, "attachment_key": "FR1"}, res)
            with self.assertRaisesRegex(ValueError, "sha256"):
                require_train({**self.train, "sha256": "9" * 64}, res)


if __name__ == "__main__":
    unittest.main()
