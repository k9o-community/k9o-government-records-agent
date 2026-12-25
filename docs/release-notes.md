# Release notes

## 1.6.14

Redactions made by 1.6.13 or any earlier version may be incomplete. Versions 1.4.0 to 1.6.11 read only the first 2,000 characters of each record. In versions 1.4.0 to 1.6.13 a long request or a long part of a record could also keep the model from reading all of the text. Update, and review those redactions again.

From 1.6.14 every record is read to its last character. A setting, "What redaction reads of the request", chooses whether the model is given an excerpt of the request (the default) or none of it; every package records which. The excerpt can only add redactions; it can never remove one or lower the categories that are always redacted. Redaction makes more model calls than before.
