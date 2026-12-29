# Paint by Moonlight: Privacy Policy

*Last updated December 29, 2026*

Paint by Moonlight turns your photos into paint-by-numbers paintings on your iPhone or iPad. It
has no accounts, no ads, no tracking and no third-party analytics. It sends us feedback about a
painting when you tap Send, a print you order, and a few anonymous counts of steps in the app
(such as a first painting finished), which say nothing about who you are. This page explains
what that means in practice.

## What the app collects

Only anonymous usage counts, unless you choose to send feedback or order a print. There are no
accounts, no ads, no tracking and no third-party SDKs. The app never sends your photos, your
paintings or anything about you or your device to us or to anyone else, except what you share
yourself through the share sheet or Paint Together, when you tap Send in Give Feedback: then the
feedback you reviewed is uploaded to the developers (see Sharing and feedback below), and when you
order a print with One Big Sheet (see One Big Sheet below). The usage counts carry the name of a
step and nothing else (see Usage counts below).

Feedback is not linked to you (there is no account to
link it to), it is not used for tracking, and it is used only to fix problems in the app. The
app's privacy manifest declares no tracking and this collected data, for the app's own functions:
your notes (customer support), the app version, device model and system version with the
painting's settings and the app's log of saves (other diagnostic data), and your painting with your marks, plus your
original photo only if you switch it on (photos). The usage counts are declared as product
interaction, not linked to you and used for analytics. A print you order is the one thing linked to you:
its name, email address and postal address (contact info) and the order (purchases), used only to
print and deliver it.

## Your photos and paintings

- **Turning a photo into a painting happens entirely on your device**, including the on-device
  models that draw its lines.
- **Photos.** You pick photos with Apple's photo picker, which runs separately from the app; the
  app only receives the photo you choose. It doesn't ask to read your photo library.
- **Camera.** The app uses the camera only when you choose to take a photo for a new painting.
  The photo stays on your device unless you choose to share it (with Send Template) or send it
  to us (with Give Feedback), both below.
- **Saving to Photos.** The app adds a painting or its time-lapse to your photo library only when
  you choose Save Image or Save Video while sharing it.
- **Storage.** Your paintings, their progress and the photos they were made from are kept in the
  app's own storage on your device. They are included in your device's backups like any app's
  data, and they are deleted when you delete the app.

## Unlimited Paintings

Five new paintings are free, and a free one comes back each day, up to five at a time; every new
painting takes one, a mosaic too. Unlimited Paintings, a one-time purchase, lifts that limit and
unlocks Edit, the drawing tools. You buy it from Apple through
the App Store, under Apple's terms: Apple handles the payment and your Apple Account, and we never
receive your name, email address or payment details (Apple's sales reports to developers count
purchases without saying who made them). The app checks on your device whether you have bought
it, and counts your free paintings on your device. Nothing about it is sent to us, but for the
anonymous count of the first time its screen is shown (see Usage counts below).

## Sharing and feedback

Nothing about your paintings leaves your device unless you send or share it yourself. When you share a painting, print
it, export a time-lapse or send a template, you choose where it goes with Apple's share sheet.

**Send Template** makes a file of a painting for someone else to paint: its blank template (with
any changes you made to the drawing), its title, the settings that made it and its paints' names.
It includes the original photo only if you switch Original Photo on. It never includes your
progress. The file
goes only where you send it; it doesn't pass through us.

**Give Feedback** puts together a report that you can read before sending. It contains your
painting with the marks you drew on it and a close-up of each, your notes, the painting's
settings and progress, the app version, device model and system version, and the app's own log
of when it saved your work (when it opened and closed, which paintings and drafts it saved, and
any save that failed; no titles or anything you wrote). Your original photo
is included only if you switch it on (a painting made from one of the app's own pictures names
the picture instead).

- **Sending.** When you tap Send, the report is uploaded straight to the developers through a
  relay running on Cloudflare, and kept in a private repository on GitHub that only the
  developers can read.
- **Not linked to you.** The app has no accounts and asks for no name, email address or contact
  details, so a report is not tied to who you are. What you write in your notes is up to you:
  please leave out anything you wouldn't want us to read.
- **Your connection.** As with any request over the internet, the upload reaches Cloudflare from
  your IP address. The relay uses it only to limit how quickly one connection can send reports,
  and does not save it with the report.
- **Use.** The developers use a report only to see what went wrong with a painting and to fix it.
  It is not sold, shared for advertising or used for anything else. Cloudflare (the relay) and
  GitHub (where reports are kept) handle reports for us under their own terms.
- **How long it's kept.** We keep a report until the problem it describes is fixed, and at most
  six months.
- **Deleting a report.** To have a report deleted, email
  [support@paulbordjadze.com](mailto:support@paulbordjadze.com) with roughly when you sent it and
  what it showed. There is no account to tie it to you, so that is how we find it. The app itself
  never asks for your email address: writing to us is only for someone who wants a report deleted.
- **Your choice.** Nothing is sent unless you tap Send. If sending fails you can try again, share
  the report some other way (for example Mail, Messages or AirDrop), or cancel, which keeps what
  you wrote.

## Usage counts

To learn where people stop on the way to painting, the app counts a few steps anonymously: the
first time it is opened, the first painting started, the first painting finished, the first time
the Unlimited Paintings screen or One Big Sheet's page is shown, and each print bought. Each step
except a print bought is counted once on a device (a device updated from an earlier version counts
as opened for the first time once, too). Only the App Store's version counts; test builds don't.

- **What is sent.** The step's name, such as `first-painting-finished`, and nothing else: no
  identifier, no device, app version or settings, no photo, painting or title, and nothing about
  you. It goes to our relay on Cloudflare, which adds one to that day's count for the step.
- **What we see.** One number per step per day, such as "3 paintings finished first on December
  29". We can't tell whose steps they were, or which steps were one person's.
- **Your connection.** As with any request over the internet, it reaches Cloudflare from your IP
  address. The relay uses it only to limit how quickly one connection can send, and doesn't keep
  it.
- **How long it's kept.** The daily numbers are kept in the developers' private repository on
  GitHub for as long as they are useful to us.
- **Not tracking.** The counts are never combined with other data, shared for advertising or
  used to identify anyone.

## One Big Sheet (prints)

**One Big Sheet** prints your painting's template as one large sheet, on canvas or watercolor
paper, and posts it to you. It is the only part of the app that sends things about you, and only
when you order.

- **What is sent, and when.** When you tap to order, the sheet is uploaded: the line drawing
  with its numbers, the way Print makes it. The app traced that drawing from your photo; your
  photo itself is never uploaded. When you pay with Apple Pay, Apple gives the app the name,
  email address and postal address you choose on the Apple Pay sheet, and a payment token. Your
  card number never reaches us.
- **Who receives it.** The order goes through our relay on Cloudflare to companies that act for
  us under their own terms: **Stripe**, which takes the payment, **Prodigi**, which prints the
  sheet and posts it to you, and **Anthropic**, which sees the sheet alone (below). Prodigi
  receives the sheet, your name, email address and postal address. Stripe receives the payment
  token, the amount, and your name, email address and postal address (for its receipt and
  shipping record).
- **A check before printing.** When the sheet is uploaded, the relay shows it to Anthropic's
  Claude, which looks for pictures we can't print (someone else's characters, logos or artwork,
  or unlawful content). Anthropic receives the sheet only (no name, address or photo), under its
  commercial terms. The result is seen only by us, and you're told only if a picture can't be
  printed.
- **Prices.** To show a price, the app sends your country when you open Print, and once you pick
  an address on the Apple Pay sheet, its city, state and postcode, so the delivery cost is right.
  Nothing else.
- **How long it's kept.** The sheet is kept on the relay for 14 days, then deleted. Your address
  is kept on the relay only until Prodigi accepts the order (at most two days), and deleted then.
  Stripe and Prodigi keep their records of the order as the law requires them to (receipts, tax,
  delivery).
- **Problems with an order.** If an order can't be placed, the relay refunds it and tells the
  developers in a private note that names the order and the amount, never your name or address.
- **Not linked to an account.** The app has no accounts. Writing to
  [support@paulbordjadze.com](mailto:support@paulbordjadze.com) with the order's number (on your
  receipt) is how to ask about, or delete, an order.

## Paint Together

**Paint Together** lets you paint a picture with someone on a FaceTime call or in a Messages
conversation, through Apple's SharePlay. When you start it, the painting you chose (its template,
title, settings and paint names, like the file Send Template makes, without your photo) goes to
the others in the session with what is painted so far, and the areas each of you fills go back and
forth while you paint. It travels through Apple's SharePlay service to the other devices in the
session, under Apple's terms: it doesn't pass through us and we never see it. The app learns no
names, phone numbers or email addresses of the people in the session. When Paint Together ends,
each of you keeps the painting on your own device.

## Widgets and stickers

The app's widgets and its sticker pack for Messages show pictures of your paintings that the app
saves for them on your device (in a folder only the app and its widgets and stickers can read).
Paint One Area on a widget is counted on your device and painted in by the app the next time you
open it. Nothing about them leaves your device, except a sticker you choose to send in Messages,
which goes where you send it, under Apple's terms.

## TestFlight

If you test Paint by Moonlight through Apple's TestFlight, Apple may share crash reports and
any feedback you choose to send through TestFlight with the developer, under Apple's TestFlight
terms. Feedback you send from inside the app goes to us as described above, not through
TestFlight.

## Children

The app has no accounts and asks for no personal details from anyone, including children. The
only things it can send are the feedback described above, when its user taps Send, and a print
ordered with Apple Pay.

## Who we are and your rights

Paint by Moonlight is made by Paul Bordjadze, who is responsible for this policy and for the
feedback and orders the app sends. Wherever you live, you can ask us what we hold about you (a
feedback report you sent, or a print you ordered) and have it deleted, as far as the law lets us
delete a sale's records, by writing to the address below. If you live in
the European Union or the United Kingdom, you can also complain to your data protection
authority.

## Changes

If this policy changes, the new version will be posted on this page with a new date.

## Contact

Questions about privacy, or a request to delete a report or an order: email
[support@paulbordjadze.com](mailto:support@paulbordjadze.com).
