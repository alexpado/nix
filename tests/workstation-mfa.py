"""Exercise the generated PAM controls, with a real TOTP module and no hardware."""

import base64
import ctypes as c
import hmac
import os
from pathlib import Path
import pwd
import re
import sys
import time


login, greetd, library = sys.argv[1:]
cwd = Path.cwd()
services = cwd / "pam.d"
services.mkdir()
trace = cwd / "pam-trace"
mock = cwd / "pam-test.so"
username = pwd.getpwuid(os.getuid()).pw_name.encode()
secret = cwd / "fixture-totp"
seed = os.urandom(20)
recovery = "94827163"


def enroll():
    secret.write_bytes(base64.b32encode(seed) + b'\n" TOTP_AUTH\n' + recovery.encode() + b"\n")
    secret.chmod(0o600)


def code():
    counter = int(time.time()) // 30
    digest = hmac.digest(seed, counter.to_bytes(8, "big"), "sha1")
    offset = digest[-1] & 15
    truncated = int.from_bytes(digest[offset:offset + 4], "big") & 0x7fffffff
    return f"{truncated % 1_000_000:06d}"


rules = Path(login).read_text()
for module, role in (("unix", "password"), ("gnome_keyring", "keyring"), ("u2f", "fido")):
    rules, replaced = re.subn(
        rf"(?m)^(auth .+?) /[^ ]+/pam_{module}\.so[^#\n]*",
        rf"\1 {mock} {role} ",
        rules,
    )
    assert replaced == 1, module

# The Nix sandbox cannot switch to root. Keep the module's strict owner check
# and use the sandbox account and a private, ephemeral test file.
rules = rules.replace("secret=/var/lib/workstation-mfa/totp/${USER}", f"secret={secret}")
rules = rules.replace(" user=root", "")
(services / "login").write_text(rules)
(services / "greetd").write_text(Path(greetd).read_text())


class Message(c.Structure):
    _fields_ = [("style", c.c_int), ("text", c.c_char_p)]


class Response(c.Structure):
    _fields_ = [("text", c.c_void_p), ("status", c.c_int)]


Conversation = c.CFUNCTYPE(
    c.c_int, c.c_int, c.POINTER(c.POINTER(Message)), c.POINTER(c.POINTER(Response)), c.c_void_p
)


class ConversationData(c.Structure):
    _fields_ = [("callback", Conversation), ("data", c.c_void_p)]


libc = c.CDLL("libc.so.6")
libc.calloc.argtypes = [c.c_size_t, c.c_size_t]
libc.calloc.restype = c.c_void_p
libc.strdup.argtypes = [c.c_char_p]
libc.strdup.restype = c.c_void_p
pam = c.CDLL(library)
pam.pam_start_confdir.argtypes = [
    c.c_char_p, c.c_char_p, c.POINTER(ConversationData), c.c_char_p, c.POINTER(c.c_void_p)
]
pam.pam_authenticate.argtypes = [c.c_void_p, c.c_int]
pam.pam_end.argtypes = [c.c_void_p, c.c_int]


def authenticate(service, password, fido, otp, expected, expect_otp):
    trace.unlink(missing_ok=True)
    os.environ["PAM_TEST_FIDO"] = fido
    prompts = []

    @Conversation
    def reply(count, messages, responses, _):
        answers = {}
        for i in range(count):
            message = messages[i].contents
            if message.style in (3, 4):  # PAM_ERROR_MSG and PAM_TEXT_INFO
                continue
            label = message.text.strip()
            prompts.append(label)
            if message.style != 1:  # PAM_PROMPT_ECHO_OFF
                return 19  # PAM_CONV_ERR
            if label == b"Password:":
                answers[i] = password
            elif label == b"Verification code:" and otp is not None:
                answers[i] = otp
            else:
                return 19
        response = libc.calloc(count, c.sizeof(Response))
        if not response:
            return 5  # PAM_BUF_ERR
        responses[0] = c.cast(response, c.POINTER(Response))
        for i, answer in answers.items():
            responses[0][i].text = libc.strdup(answer.encode())
        return 0

    handle = c.c_void_p()
    conversation = ConversationData(reply, None)
    status = pam.pam_start_confdir(service, username, c.byref(conversation), os.fsencode(services), c.byref(handle))
    assert status == 0, (service, status)
    status = pam.pam_authenticate(handle, 0)
    pam.pam_end(handle, status)
    assert (status == 0) == expected, (service, fido, expected, status, prompts)
    assert prompts[0:1] == [b"Password:"], prompts
    second_factor_prompts = prompts[1:]
    assert bool(second_factor_prompts) == expect_otp, prompts
    assert all(prompt == b"Verification code:" for prompt in second_factor_prompts), prompts
    assert trace.read_text().splitlines() == (
        ["password", "keyring", "fido"] if password == "fixture-password" else ["password"]
    )


for service in (b"login", b"greetd"):
    enroll()
    password = "fixture-password"
    authenticate(service, password, "valid", None, True, False)
    authenticate(service, password, "absent", code(), True, True)
    authenticate(service, password, "invalid", code(), True, True)
    authenticate(service, password, "absent", None, False, True)
    authenticate(service, password, "invalid", "invalid", False, True)
    authenticate(service, "wrong", "valid", code(), False, False)
    authenticate(service, "wrong", "absent", code(), False, False)
    authenticate(service, "", "valid", None, False, False)
    authenticate(service, password, "absent", recovery, True, True)
    authenticate(service, password, "absent", recovery, False, True)
    secret.unlink()
    authenticate(service, password, "absent", code(), False, True)
    secret.write_text("invalid secret!\n")
    secret.chmod(0o600)
    authenticate(service, password, "absent", code(), False, True)
