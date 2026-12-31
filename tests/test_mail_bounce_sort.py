import os, sys, unittest
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mail_bounce_sort as s


class FakeIMAP:
    def __init__(self, hits): self.hits, self.asked = hits, []
    def uid(self, cmd, charset, *criteria):
        val = criteria[-1]
        self.asked.append(val if len(criteria) == 2 else criteria)
        return "OK", [b" ".join(self.hits.get(val.strip('"'), []))]


class BounceSortTest(unittest.TestCase):
    def test_union_of_senders_sorted_numerically(self):
        M = FakeIMAP({"Mail Delivery": [b"10", b"9"], "MAILER-DAEMON": [b"9", b"100"]})
        self.assertEqual(s.bounce_uids(M), [b"9", b"10", b"100"])
        self.assertEqual(M.asked, ['"Mail Delivery"', '"MAILER-DAEMON"', '"postmaster@"'])

    def test_since_narrows_the_search(self):
        # The Archive pass: only recent notices, so years of filed mail are not re-read.
        M = FakeIMAP({"MAILER-DAEMON": [b"7"]})
        self.assertEqual(s.bounce_uids(M, "17-Dec-2026"), [b"7"])
        self.assertEqual(M.asked[0], ("SINCE", "17-Dec-2026", "FROM", '"Mail Delivery"'))

    def test_imap_date_is_english_whatever_the_locale(self):
        self.assertEqual(s.imap_date(1798675200), "31-Dec-2026")
        self.assertEqual(s.imap_date(1796601600), "07-Dec-2026")

    def test_archived_notices_are_counted_where_they_lie(self):
        # A notice read on a phone and archived inside the ten minutes used to
        # be lost: the person's bounce was never counted. Counted, not moved.
        class Box:
            def __init__(self): self.calls, self.box = [], None
            def login(self, *a): pass
            def create(self, *a): pass
            def subscribe(self, *a): pass
            def logout(self): pass
            def select(self, box, readonly=False):
                self.box = box
                return "OK", [b"1"]
            def uid(self, cmd, *args):
                self.calls.append((self.box, cmd) + args[-1:])
                if cmd == "SEARCH":
                    return "OK", [b"5" if self.box == "Archive" and "MAILER-DAEMON" in args[-1] else b""]
                if cmd == "FETCH":
                    return "OK", [(b"5 (FLAGS () BODY[] {3}", b"hey"), b")"]
                return "OK", [b""]
        box = Box()
        real, argv = s.imaplib.IMAP4_SSL, sys.argv
        os.environ.update(SMTP_HOST="smtp.example.com", SMTP_USER="u", SMTP_PASSWORD="p")
        s.imaplib.IMAP4_SSL, sys.argv = (lambda host: box), ["mail_bounce_sort.py"]
        try:
            s.main()
        finally:
            s.imaplib.IMAP4_SSL, sys.argv = real, argv
        self.assertIn(("Archive", "STORE", "($FacCounted)"), box.calls)
        self.assertFalse([c for c in box.calls if c[1] == "MOVE"], "nothing in Archive is moved")

    def test_nothing_to_move(self):
        self.assertEqual(s.bounce_uids(FakeIMAP({})), [])

    def test_imap_host_from_smtp(self):
        os.environ.pop("IMAP_HOST", None); os.environ["SMTP_HOST"] = "smtp.privateemail.com"
        self.assertEqual(s.imap_host(), "mail.privateemail.com")


if __name__ == "__main__":
    unittest.main()
