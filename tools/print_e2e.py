#!/usr/bin/env python3
"""One Big Sheet against the deployed relay, end to end, in its sandbox (stdlib only).

    tools/print_e2e.py [--relay URL] [--product canvas-16x24] [--country US] [--only NAME]

Runs each case below against the relay (FeedbackUploader.endpoint's Worker) and prints what it
answered and what the case expected. It refuses to go on unless the quote says `sandbox`: it
never orders from a live relay. With STRIPE_SECRET_KEY set on the relay (a test key), orders are
paid with Stripe's Apple Pay stubs ("ApplePayStubs~<card>~<cents>~<currency>~<uuid>" with an empty
pk_token), so no real card is used; Prodigi's sandbox prints nothing.

Cases: quote (200, sandbox), bad-product (400), no-sheet (412), moved-price (409), declined (402),
paid (201, paid), paid-again (201, the same order: an order is charged and placed once),
not-pdf (415). A placed order's acceptance shows only in the relay's log and, if it fails, as
an issue in the feedback repository (print.js, `advance`).
"""

import argparse
import base64
import json
import secrets
import sys
import urllib.error
import urllib.request
import uuid

RELAY = "https://moonlight-feedback.paul-bordjadze.workers.dev"
RECIPIENT = {"name": "Test Order", "email": "test@example.com", "line1": "1 Test Street",
             "city": "New York", "state": "NY", "zip": "10001", "country": "US"}


def call(method, url, body=None, kind="application/json"):
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    request = urllib.request.Request(url, data=data, method=method, headers={"user-agent": "print-e2e/1", **({"content-type": kind} if data is not None else {})})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            text = answer.read().decode(errors="replace")
            return answer.status, text
    except urllib.error.HTTPError as error:
        return error.code, error.read().decode(errors="replace")


def sheet_pdf(width_in=16, height_in=24):
    """A one-page PDF of the sheet's size with a few lines and a number on it."""
    w, h = width_in * 72, height_in * 72
    content = f"4 w 72 72 m {w - 72} {h - 72} l S 72 {h - 72} m {w - 72} 72 l S BT /F1 96 Tf {w / 2} {h / 2} Td (7) Tj ET".encode()
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w} {h}] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>".encode(),
        b"<< /Length " + str(len(content)).encode() + b" >>\nstream\n" + content + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    out = bytearray(b"%PDF-1.7\n")
    offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    out += b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets)
    out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


def payment(card, price, currency):
    cents = round(float(price) * 100)
    return {"data": base64.b64encode(b"{}").decode(), "network": "Visa", "instrument": "Visa 4242",
            "transactionId": f"ApplePayStubs~{card}~{cents}~{currency}~{uuid.uuid4()}"}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--relay", default=RELAY)
    parser.add_argument("--product", default="canvas-16x24")
    parser.add_argument("--country", default="US")
    parser.add_argument("--only")
    args = parser.parse_args()
    base = args.relay.rstrip("/") + "/v1/print"

    status, text = call("POST", f"{base}/quotes", {"product": args.product, "country": args.country})
    print(f"quote: {status} {text}")
    if status != 200:
        sys.exit("No quote: stopping.")
    quote = json.loads(text)
    if "sandbox" not in quote:
        sys.exit("The relay is live: this tool orders only from its sandbox. Stopping.")
    price, currency = quote["price"], quote["currency"]
    place = {"country": "US", "city": RECIPIENT["city"], "state": RECIPIENT["state"], "zip": RECIPIENT["zip"]}
    pdf = sheet_pdf()

    def order(key, card="4242424242424242", at=price):
        return call("POST", f"{base}/orders", {"key": key, "product": args.product, "recipient": RECIPIENT,
                                               "price": at, "currency": currency, "payment": payment(card, at, currency), "quotedAt": place})

    results = []

    def case(name, expected, run):
        if args.only and args.only != name:
            return
        status, text = run()
        ok = status in expected
        results.append(ok)
        print(f"{'ok ' if ok else 'BAD'} {name}: {status} (expected {'/'.join(map(str, expected))}) {text[:200]}")

    case("bad-product", [400], lambda: call("POST", f"{base}/quotes", {"product": "poster-99", "country": "US"}))
    case("no-sheet", [412], lambda: order(secrets.token_hex(16)))
    case("not-pdf", [415], lambda: call("PUT", f"{base}/sheets/{secrets.token_hex(16)}", b"GIF89a....", "application/pdf"))

    def moved():
        key = secrets.token_hex(16)
        call("PUT", f"{base}/sheets/{key}", pdf, "application/pdf")
        return order(key, at=f"{float(price) - 1:.2f}")
    case("moved-price", [409], moved)

    def declined():
        key = secrets.token_hex(16)
        call("PUT", f"{base}/sheets/{key}", pdf, "application/pdf")
        return order(key, card="4000000000000002")
    case("declined", [402], declined)

    paid_key = secrets.token_hex(16)

    def paid():
        status, text = call("PUT", f"{base}/sheets/{paid_key}", pdf, "application/pdf")
        if status != 200:
            return status, f"sheet upload: {text}"
        return order(paid_key)
    case("paid", [201], paid)
    case("paid-again", [201], lambda: order(paid_key))
    print(f"{sum(results)} of {len(results)} as expected; the paid order's key is {paid_key}")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
