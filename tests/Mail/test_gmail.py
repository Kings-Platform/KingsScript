"""Scripts/Mail/Gmail/gmail.py: message building, secrets, account check, send, attachments, auth and status.
The Google libraries and keyring are replaced by mocks before the script is imported (they need not be
installed): no mail is read or sent, no browser opens and the real Keychain is never touched.

Scenario map:
  html_to_text / safe_name / parts   pure helpers
  account / secret                   the address is lowered and required; an env var wins over the Keychain
  build_message                      From with and without a name, To/Cc/Bcc, reply headers, text file, HTML
                                     file (text + html parts), stdin, attachments with their types; a missing
                                     attachment and a total over 25 MB exit
  credentials                        valid token reused; expired one refreshed and saved; non-interactive
                                     without a usable token -> None
  connect                            a token of another account is deleted and the command exits
  send                               --draft only creates the draft; otherwise sends it; --thread goes in the body
  attachments                        saves each attachment under a safe name, honors --filter, none -> exit
  auth                               --client must be a Desktop-app JSON; a good one is stored in the Keychain
  status                             account, client and token lines
"""
import base64
import contextlib
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[2] / "Scripts" / "Mail" / "Gmail" / "gmail.py"
THIRD_PARTY = ["keyring", "google", "google.auth", "google.auth.transport", "google.auth.transport.requests",
               "google.oauth2", "google.oauth2.credentials", "google_auth_oauthlib", "google_auth_oauthlib.flow",
               "googleapiclient", "googleapiclient.discovery", "googleapiclient.http"]


def load_module():
    stubs = {name: mock.MagicMock() for name in THIRD_PARTY}
    with mock.patch.dict(sys.modules, stubs):
        spec = importlib.util.spec_from_file_location("kings_gmail", SCRIPT)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    return module


class GmailCase(unittest.TestCase):
    def setUp(self):
        self.module = load_module()
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(self.tmp, ignore_errors=True))
        env = mock.patch.dict(os.environ, {"KINGS_MAIL_ACCOUNT": "Me@Example.com"})
        env.start()
        self.addCleanup(env.stop)
        for name in ("KINGS_MAIL_NAME", "KINGS_MAIL_CLIENT", "KINGS_MAIL_TOKEN"):
            os.environ.pop(name, None)
        self.keyring = self.module.keyring
        self.keyring.get_password.return_value = None

    def args(self, **overrides):
        values = dict(to=["a@x.test"], cc=[], bcc=[], subject="Hi", body=str(self.body("text.txt", "Hello")),
                      attach=[], thread=None, in_reply_to=None, draft=False)
        values.update(overrides)
        return SimpleNamespace(**values)

    def body(self, name, content):
        path = self.tmp / name
        path.write_text(content, encoding="utf-8")
        return path

    def fails(self, function, *args):
        err = io.StringIO()
        with contextlib.redirect_stderr(err), self.assertRaises(SystemExit) as raised:
            function(*args)
        self.assertEqual(raised.exception.code, 1)
        return err.getvalue()


class TestHelpers(GmailCase):
    def test_html_to_text_turns_blocks_into_lines_and_drops_tags(self):
        # Given
        html = "<p>Hello &amp; welcome</p><div>Line<br/>two</div><ul><li>a</li><li>b</li></ul>\n\n\n\n<b>end</b>"
        # When
        text = self.module.html_to_text(html)
        # Then
        self.assertEqual(text, "Hello & welcome\nLine\ntwo\na\nb\n\nend")

    def test_safe_name_replaces_path_separators_and_never_returns_empty(self):
        # Given / When / Then
        self.assertEqual(self.module.safe_name("a/b\\c:d.pdf"), "a_b_c_d.pdf")
        self.assertEqual(self.module.safe_name("   "), "attachment")

    def test_parts_walks_nested_parts_depth_first(self):
        # Given
        payload = {"id": 1, "parts": [{"id": 2, "parts": [{"id": 3}]}, {"id": 4, "parts": None}]}
        # When / Then
        self.assertEqual([p["id"] for p in self.module.parts(payload)], [1, 2, 3, 4])

    def test_account_is_lowered_and_required(self):
        # Given / When / Then
        self.assertEqual(self.module.account(), "me@example.com")
        os.environ["KINGS_MAIL_ACCOUNT"] = "  "
        self.assertIn("KINGS_MAIL_ACCOUNT is not set", self.fails(self.module.account))

    def test_secret_prefers_the_environment_over_the_keychain(self):
        # Given a Keychain value and an env var
        self.keyring.get_password.return_value = "from-keychain"
        # When / Then the Keychain answers until the env var exists
        self.assertEqual(self.module.secret("KINGS_MAIL_CLIENT"), "from-keychain")
        self.keyring.get_password.assert_called_with("kings", "KINGS_MAIL_CLIENT")
        os.environ["KINGS_MAIL_CLIENT"] = "from-env"
        self.assertEqual(self.module.secret("KINGS_MAIL_CLIENT"), "from-env")


class TestBuildMessage(GmailCase):
    def test_build_message_headers_with_a_display_name(self):
        # Given
        os.environ["KINGS_MAIL_NAME"] = "Gui R"
        args = self.args(to=["a@x.test", "b@x.test"], cc=["c@x.test"], bcc=["d@x.test"], in_reply_to="<id@x>")
        # When
        msg = self.module.build_message(args)
        # Then
        self.assertEqual(msg["From"], "Gui R <me@example.com>")
        self.assertEqual(msg["To"], "a@x.test, b@x.test")
        self.assertEqual((msg["Cc"], msg["Bcc"]), ("c@x.test", "d@x.test"))
        self.assertEqual((msg["In-Reply-To"], msg["References"]), ("<id@x>", "<id@x>"))
        self.assertEqual(msg.get_content().strip(), "Hello")

    def test_build_message_without_name_cc_or_reply_headers(self):
        # Given / When
        msg = self.module.build_message(self.args())
        # Then
        self.assertEqual(msg["From"], "me@example.com")
        self.assertIsNone(msg["Cc"])
        self.assertIsNone(msg["In-Reply-To"])

    def test_build_message_html_body_has_a_text_and_an_html_part(self):
        # Given
        html = self.body("mail.html", "<p>Hi <b>there</b></p>")
        # When
        msg = self.module.build_message(self.args(body=str(html)))
        # Then
        self.assertEqual(msg.get_content_type(), "multipart/alternative")
        plain, alternative = list(msg.iter_parts())
        self.assertEqual(plain.get_content().strip(), "Hi there")
        self.assertIn("<b>there</b>", alternative.get_content())

    def test_build_message_reads_the_body_from_stdin_even_with_an_html_name(self):
        # Given
        # When
        with mock.patch("sys.stdin", io.StringIO("from stdin")):
            msg = self.module.build_message(self.args(body="-"))
        # Then
        self.assertEqual(msg.get_content().strip(), "from stdin")

    def test_build_message_attaches_files_with_their_type(self):
        # Given
        pdf = self.tmp / "cv.pdf"
        pdf.write_bytes(b"%PDF-1")
        blob = self.tmp / "data.unknownext"
        blob.write_bytes(b"x")
        # When
        msg = self.module.build_message(self.args(attach=[str(pdf), str(blob)]))
        # Then
        attached = list(msg.iter_attachments())
        self.assertEqual([(a.get_filename(), a.get_content_type()) for a in attached],
                         [("cv.pdf", "application/pdf"), ("data.unknownext", "application/octet-stream")])

    def test_build_message_with_a_missing_attachment_exits_naming_it(self):
        # Given
        missing = str(self.tmp / "nope.pdf")
        # When
        error = self.fails(self.module.build_message, self.args(attach=[missing]))
        # Then
        self.assertEqual(error.strip(), f"Attachment not found: {missing}")

    def test_build_message_over_the_gmail_limit_exits(self):
        # Given two files that together pass a (lowered) limit
        files = []
        for name in ("a.bin", "b.bin"):
            path = self.tmp / name
            path.write_bytes(b"x" * 600)
            files.append(str(path))
        self.module.GMAIL_LIMIT = 1000
        # When
        error = self.fails(self.module.build_message, self.args(attach=files))
        # Then
        self.assertIn("Attachments exceed 25 MB", error)


class TestCredentials(GmailCase):
    def creds(self, valid=False, expired=False, refresh_token="r"):
        return mock.MagicMock(valid=valid, expired=expired, refresh_token=refresh_token,
                              to_json=mock.Mock(return_value='{"saved": true}'))

    def test_credentials_reuses_a_valid_token(self):
        # Given
        os.environ["KINGS_MAIL_TOKEN"] = "{}"
        valid = self.creds(valid=True)
        self.module.Credentials.from_authorized_user_info.return_value = valid
        # When / Then
        self.assertIs(self.module.credentials(), valid)
        self.keyring.set_password.assert_not_called()

    def test_credentials_refreshes_an_expired_token_and_saves_it(self):
        # Given
        os.environ["KINGS_MAIL_TOKEN"] = "{}"
        expired = self.creds(expired=True)
        self.module.Credentials.from_authorized_user_info.return_value = expired
        # When
        result = self.module.credentials()
        # Then
        self.assertIs(result, expired)
        expired.refresh.assert_called_once()
        self.keyring.set_password.assert_called_once_with("kings", "KINGS_MAIL_TOKEN", '{"saved": true}')

    def test_credentials_non_interactive_without_a_usable_token_returns_none(self):
        # Given an expired token whose refresh fails
        os.environ["KINGS_MAIL_TOKEN"] = "{}"
        expired = self.creds(expired=True)
        expired.refresh.side_effect = RuntimeError("revoked")
        self.module.Credentials.from_authorized_user_info.return_value = expired
        # When / Then
        self.assertIsNone(self.module.credentials(interactive=False))
        self.module.InstalledAppFlow.from_client_config.assert_not_called()

    def test_credentials_without_a_token_starts_the_browser_flow_for_the_account(self):
        # Given a stored OAuth client and no token
        os.environ["KINGS_MAIL_CLIENT"] = '{"installed": {}}'
        flow = self.module.InstalledAppFlow.from_client_config.return_value
        flow.run_local_server.return_value = self.creds(valid=True)
        # When
        self.module.credentials()
        # Then
        flow.run_local_server.assert_called_once_with(port=0, login_hint="me@example.com", open_browser=True)
        self.keyring.set_password.assert_called_once()

    def test_credentials_without_an_oauth_client_exits_with_the_hint(self):
        # Given no token and no client
        # When
        error = self.fails(self.module.credentials)
        # Then
        self.assertIn("kings mail auth --client", error)


class TestConnect(GmailCase):
    def test_connect_drops_a_token_that_belongs_to_another_account(self):
        # Given
        gmail = self.module.build.return_value
        gmail.users.return_value.getProfile.return_value.execute.return_value = {"emailAddress": "Other@x.test"}
        with mock.patch.object(self.module, "credentials", return_value=object()):
            # When
            error = self.fails(self.module.connect)
        # Then
        self.assertIn("Signed in as other@x.test, expected me@example.com", error)
        self.keyring.delete_password.assert_called_once_with("kings", "KINGS_MAIL_TOKEN")

    def test_connect_returns_the_client_for_the_configured_account(self):
        # Given
        gmail = self.module.build.return_value
        gmail.users.return_value.getProfile.return_value.execute.return_value = {"emailAddress": "ME@example.com"}
        with mock.patch.object(self.module, "credentials", return_value=object()):
            # When / Then
            self.assertIs(self.module.connect(), gmail)
        self.keyring.delete_password.assert_not_called()


class TestSend(GmailCase):
    def run_send(self, **overrides):
        gmail = mock.MagicMock()
        drafts = gmail.users.return_value.drafts.return_value
        drafts.create.return_value.execute.return_value = {"id": "D1", "message": {"threadId": "T1"}}
        drafts.send.return_value.execute.return_value = {"id": "M1", "threadId": "T1"}
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.object(self.module, "connect", return_value=gmail), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.module.command_send(self.args(**overrides))
        return drafts, out.getvalue(), err.getvalue()

    def test_send_creates_a_draft_and_sends_it(self):
        # Given / When
        drafts, out, err = self.run_send(subject="Hello")
        # Then
        self.assertEqual(out, "sent M1 thread T1\n")
        drafts.send.assert_called_once_with(userId="me", body={"id": "D1"})
        self.assertEqual(drafts.create.call_args.kwargs["body"], {})
        self.assertIn("Subject: Hello", err)
        self.assertIn("Attachments: none", err)

    def test_send_with_draft_flag_never_sends(self):
        # Given / When
        drafts, out, _ = self.run_send(draft=True)
        # Then
        self.assertEqual(out, "draft D1 thread T1\n")
        drafts.send.assert_not_called()

    def test_send_with_a_thread_puts_its_id_in_the_draft(self):
        # Given / When
        drafts, _, _ = self.run_send(thread="T9")
        # Then
        self.assertEqual(drafts.create.call_args.kwargs["body"], {"message": {"threadId": "T9"}})

    def test_send_with_a_bad_attachment_never_connects(self):
        # Given
        with mock.patch.object(self.module, "connect") as connect:
            # When
            self.fails(self.module.command_send, self.args(attach=[str(self.tmp / "nope")]))
        # Then
        connect.assert_not_called()


class TestAttachments(GmailCase):
    def message(self):
        def data(text):
            return base64.urlsafe_b64encode(text.encode()).decode()
        payload = {"parts": [
            {"filename": "", "body": {}},
            {"filename": "CV.pdf", "body": {"attachmentId": "A1"}},
            {"filename": "a/b.txt", "body": {"attachmentId": "A2"}, "parts": [{"filename": "nested.pdf", "body": {"attachmentId": "A3"}}]},
        ]}
        return {"id": "M1", "payload": payload}, {"A1": data("pdf"), "A2": data("txt"), "A3": data("nested")}

    def run_attachments(self, **overrides):
        message, data = self.message()
        users = mock.MagicMock()
        users.threads.return_value.get.return_value.execute.return_value = {"messages": [message]}
        users.messages.return_value.get.return_value.execute.return_value = message
        users.messages.return_value.attachments.return_value.get.side_effect = \
            lambda userId, messageId, id: mock.Mock(execute=lambda: {"data": data[id]})
        values = dict(thread="T1", message=None, out=str(self.tmp / "out"), filter=None)
        values.update(overrides)
        out = io.StringIO()
        with mock.patch.object(self.module, "connect", return_value=mock.Mock(users=lambda: users)), \
                contextlib.redirect_stdout(out):
            self.module.command_attachments(SimpleNamespace(**values))
        return users, out.getvalue().split()

    def test_attachments_saves_every_attachment_under_a_safe_name(self):
        # Given / When
        users, printed = self.run_attachments()
        # Then
        out = self.tmp / "out"
        self.assertEqual(sorted(printed), sorted(str(out / n) for n in ("CV.pdf", "a_b.txt", "nested.pdf")))
        self.assertEqual((out / "CV.pdf").read_text(), "pdf")
        self.assertEqual((out / "nested.pdf").read_text(), "nested")
        users.threads.return_value.get.assert_called_once_with(userId="me", id="T1")

    def test_attachments_of_a_single_message_use_the_message_endpoint(self):
        # Given / When
        users, _ = self.run_attachments(thread=None, message="M1")
        # Then
        users.messages.return_value.get.assert_called_once_with(userId="me", id="M1")
        users.threads.return_value.get.assert_not_called()

    def test_attachments_filter_matches_names_ignoring_case(self):
        # Given / When
        _, printed = self.run_attachments(filter="cv")
        # Then
        self.assertEqual(printed, [str(self.tmp / "out" / "CV.pdf")])

    def test_attachments_without_a_match_exits(self):
        # Given / When
        with self.assertRaises(SystemExit) as raised, contextlib.redirect_stderr(io.StringIO()):
            self.run_attachments(filter="zzz")
        # Then
        self.assertEqual(raised.exception.code, 1)


class TestAuthAndStatus(GmailCase):
    def test_auth_rejects_a_client_file_that_is_not_a_desktop_app(self):
        # Given
        client = self.body("client.json", json.dumps({"web": {}}))
        # When
        error = self.fails(self.module.command_auth, SimpleNamespace(client=str(client)))
        # Then
        self.assertIn('no "installed" key', error)
        self.keyring.set_password.assert_not_called()

    def test_auth_stores_a_desktop_client_then_authorizes(self):
        # Given
        client = self.body("client.json", json.dumps({"installed": {"client_id": "x"}}))
        out = io.StringIO()
        # When
        with mock.patch.object(self.module, "connect") as connect, contextlib.redirect_stdout(out), \
                contextlib.redirect_stderr(io.StringIO()):
            self.module.command_auth(SimpleNamespace(client=str(client)))
        # Then
        self.keyring.set_password.assert_called_once_with("kings", "KINGS_MAIL_CLIENT", '{"installed": {"client_id": "x"}}')
        connect.assert_called_once()
        self.assertEqual(out.getvalue(), "authorized me@example.com\n")

    def test_status_reports_account_client_and_token(self):
        # Given a client in the Keychain and no usable token
        os.environ["KINGS_MAIL_CLIENT"] = "{}"
        out = io.StringIO()
        # When
        with mock.patch.object(self.module, "credentials", return_value=None) as credentials, contextlib.redirect_stdout(out):
            self.module.command_status(SimpleNamespace())
        # Then
        credentials.assert_called_once_with(interactive=False)
        self.assertEqual(out.getvalue().splitlines(), [
            "account: Me@Example.com", "client: keychain", "token: missing or expired (run kings mail auth)"])

    def test_status_with_nothing_configured(self):
        # Given
        del os.environ["KINGS_MAIL_ACCOUNT"]
        out = io.StringIO()
        # When
        with mock.patch.object(self.module, "credentials", return_value=object()), contextlib.redirect_stdout(out):
            self.module.command_status(SimpleNamespace())
        # Then
        self.assertEqual(out.getvalue().splitlines(), ["account: not set", "client: missing", "token: valid"])


if __name__ == "__main__":
    unittest.main()
