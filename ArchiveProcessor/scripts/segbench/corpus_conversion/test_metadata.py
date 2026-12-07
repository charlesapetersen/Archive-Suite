import json
import unittest
from uuid import UUID

import metadata


SEED = UUID("5c39b76b-af97-4869-8b20-c22b985ceb5c")


def day(value, quote="14 March 1968"):
    return {"date": value, "quote": quote, "uncertain": False}


class MetadataTests(unittest.TestCase):
    def merge(self, tags, model=None, colour=None):
        return metadata.merge(tags, colour, model, model_route="scratch route", revision_seed=SEED)

    def test_only_verbatim_subjects_and_finder_facts(self):
        tags = ["Unread", "P10", "Red", "Field work", "Field work", "P07", "  Retain spaces  "]
        result = self.merge(tags, {"subjects": ["Rejected"], "subject_tags": ["Also rejected"]}, 6)
        self.assertEqual(result["legacyFinderTags"], tags)
        self.assertEqual(result["fileFields"]["quality"]["value"], 3)
        self.assertEqual(result["fileFields"]["readState"]["value"], "unread")
        self.assertEqual(result["fileFields"]["colour"]["value"], "red")
        self.assertEqual(result["documentFields"]["itemType"]["value"], "box")
        self.assertEqual(result["documentFields"]["subjects"]["value"], tags[3:])
        self.assertNotIn("subjects", self.merge(["Unread", "P10"], {"subjects": ["Rejected"]})["documentFields"])

    def test_undated_and_matching_partial_dates(self):
        for tags in ([], ["1960s"], ["1968"], ["1968", "03 March"], ["1968", "Date Uncertain"]):
            with self.subTest(tags=tags):
                field = self.merge(tags, {"documentDate": day("1968-03-14")})["documentFields"]["documentDate"]
                self.assertEqual((field["origin"], field["value"]["date"]), ("model", "1968-03-14"))
                self.assertNotIn("checkedRevision", field)
                self.assertEqual(field["evidence"][0]["quote"], "14 March 1968")
                if tags:
                    self.assertEqual(field["evidence"][1]["source"], "finder-tags")
                    self.assertIn(tags[0], field["evidence"][1]["quote"])

    def test_checked_partial_preserved(self):
        field = self.merge(["1968", " checked DATE "], {"documentDate": day("1968-03-14")})["documentFields"]["documentDate"]
        self.assertEqual((field["origin"], field["value"]["date"]), ("imported", "1968"))
        self.assertEqual(field["checkedRevision"], field["fieldRevision"])
        self.assertEqual(field["evidence"][1]["observedValue"]["date"], "1968-03-14")

    def test_conflicting_parent_retains_original_and_logs_candidate(self):
        for tags in (["1968"], ["1968", "Checked Date"], ["1969", "2 February"]):
            with self.subTest(tags=tags):
                result = self.merge(tags, {"documentDate": day("1969-03-14", "14 March 1969")})
                field = result["documentFields"]["documentDate"]
                self.assertEqual(field["origin"], "imported")
                self.assertEqual(field["value"]["date"], "1969-02" if len(tags) > 1 and tags[1][0] == "2" else "1968")
                self.assertEqual(field["evidence"][1]["observedValue"]["date"], "1969-03-14")
                self.assertEqual(result["conflicts"][0]["reason"], "model-date-conflict")

    def test_invalid_unquoted_and_uncertain_dates_cannot_refine(self):
        result = self.merge(["Unread"], {"documentDate": day("1968-03-14", "")})
        self.assertNotIn("documentDate", result["documentFields"])
        self.assertEqual(result["conflicts"][0]["reason"], "model-date-unquoted")
        result = self.merge(["1967", "1968"], {"documentDate": day("1968-03-14")})
        self.assertEqual(result["documentFields"]["documentDate"]["value"]["date"], "1968")
        self.assertEqual(result["documentFields"]["subjects"]["value"], ["1967"])
        result = self.merge(["1968"], {"documentDate": {**day("1968-03-14"), "uncertain": True}})
        self.assertEqual(result["documentFields"]["documentDate"]["value"]["date"], "1968")
        result = self.merge(["2000", "02 February", "Day 31"], {"documentDate": day("2000-02-29", "29 February 2000")})
        self.assertEqual(result["documentFields"]["documentDate"]["value"]["date"], "2000-02")
        self.assertEqual(result["conflicts"][0]["reason"], "legacy-date-incomplete")

    def test_historical_wire_and_sent_with_are_independent(self):
        tags = ["Date -43-03", "Sent With -42-03-10", "Checked Sent With"]
        result = self.merge(tags, {"documentDate": day("-43-03-15", "15 March 44 BCE")})
        fields = result["documentFields"]
        self.assertEqual(fields["documentDate"]["value"]["date"], "-43-03-15")
        self.assertEqual(fields["sentWith"]["value"]["date"], "-42-03-10")
        self.assertEqual(fields["sentWith"]["checkedRevision"], fields["sentWith"]["fieldRevision"])
        result = self.merge(["Date 1775..1783"], {"documentDate": day("1781-06", "June 1781")})
        self.assertEqual(result["documentFields"]["documentDate"]["value"]["date"], "1775..1783")
        self.assertIsNone(metadata._date("1900-02-29"))
        self.assertIsNotNone(metadata._date("0-02-29"))
        self.assertIsNone(metadata._date("-0"))
        self.assertIsNone(metadata._date("1959..1958"))

    def test_only_legacy_value_gets_check_and_seed_freezes_replay(self):
        tags = ["Checked Title"]
        model = {"title": {"value": "New title", "quote": "New title"}, "senders": ["A; B", "Person C"]}
        result = self.merge(tags, model)
        self.assertEqual(result, self.merge(tags, model))
        fields = result["documentFields"]
        self.assertNotIn("checkedRevision", fields["title"])
        self.assertEqual(fields["senders"]["value"], ["A; B", "Person C"])
        second = self.merge(tags, {"title": "Another title"})
        self.assertNotEqual(fields["title"]["fieldRevision"], second["documentFields"]["title"]["fieldRevision"])

    def test_container_markers_and_enclosures(self):
        result = self.merge(["Purple", "Unread"], {
            "containerLabel": {"text": "Folder 12", "quote": "Folder 12"},
            "enclosureCue": {"sentWithQuote": "Enclosed is the report", "fileID": "foreign"},
        })
        self.assertEqual(result["containerLabel"]["kind"], "folder")
        self.assertEqual(result["containerLabel"]["text"], "Folder 12")
        self.assertEqual(result["enclosureCue"], {"sentWithQuote": "Enclosed is the report"})
        self.assertNotIn("containerLabel", self.merge(["Unread"], {"containerLabel": "Guessed label"}))
        self.assertNotIn("itemType", self.merge(["Red", "Purple"])["documentFields"])
        result = self.merge(["Box", "Purple"])
        self.assertEqual(result["documentFields"]["itemType"]["value"], "box")
        self.assertEqual(result["documentFields"]["subjects"]["value"], ["Purple"])

    def test_prompt_and_reply_are_limited_to_supplied_ocr(self):
        own = 'Title line\nReport enclosed.\n{phase1_near}\n'
        neighbours = [("P1", "3 May 1958\nEnclosed is the assembly report.")]
        prompt = metadata.unified_prompt(own, neighbours, item_type="folder")
        self.assertNotIn("subject_tags", prompt)
        self.assertIn("container_label", prompt)
        self.assertIn("[P1]", prompt)
        self.assertIn("{phase1_near}", prompt)
        result = metadata.normalize_unified_reply(json.dumps({
            "kind": "report",
            "title": {"value": "Title line", "quote": "title line"},
            "date": {"year": 1958, "month": 5, "day": 3, "source": "P1", "quote": "3 May 1958"},
            "sender": [{"name": "Unquoted", "quote": "Hallucination"}],
            "publication_date": {"value": "1958", "quote": "3 May 1958"},
            "subject_tags": ["Rejected"],
            "enclosure": {"sent_with_previous": True, "sent_with_quote": "Enclosed is the assembly report."},
            "sent_with_date": {"value": "1958-05-03", "quote": "3 May 1958"},
        }), own, neighbours)
        self.assertEqual(result["documentDate"], {"date": "1958", "uncertain": True, "quote": "3 May 1958",
                                                 "source": "P1"})
        self.assertEqual(result["sentWith"]["value"], "1958-05-03")
        self.assertEqual(result["title"]["value"], "Title line")
        self.assertNotIn("subjects", result)
        self.assertNotIn("senders", result)
        self.assertNotIn("publicationDate", result)
        with self.assertRaises(ValueError):
            metadata.normalize_unified_reply('{"subjects": []}', own)

    def test_quoted_historical_date_keeps_its_wire_year(self):
        result = metadata.normalize_unified_reply(json.dumps({
            "date": {"year": -43, "month": 3, "day": 15, "source": "self", "quote": "15 March 44 BCE"}
        }), "15 March 44 BCE")
        self.assertEqual(result["documentDate"]["date"], "-43-03-15")


if __name__ == "__main__":
    unittest.main()
