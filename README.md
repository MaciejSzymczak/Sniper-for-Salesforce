<h1 align="center">🎯 Sniper for Salesforce</h1>
<p align="center"><b>Run Apex code for a series of records, quickly and safely.</b></p>

---

## What is Sniper?

Think of Sniper as an extension of **Data Loader**:

| Tool            | What it does                                        |
|-----------------|-----------------------------------------------------|
| **Data Loader** | Uploads a series of records                         |
| **Sniper**      | Runs the Apex code you give it for a series of records |

### Typical use cases

- 🔒 Locking a batch of opportunities
- 🔗 Merging a long list of contacts
- 🔁 Running assignment rules
- 🛠️ Data fixes that need Apex, not just a field update

It is as easy as it looks, and it saves a lot of time.

Sniper is **free** to use.

## Example

```apex
Approval.lock('0064J000005Qk7cQAC');
Approval.lock('0064J000005Qk7dQAC');
Approval.lock('0064J000005Qk7eQAC');
Approval.lock('0064J000005Qk7fQAC');
Approval.lock('0064J000005Qk7gQAC');
```

Sniper runs each line for you, one after another.

## Requirements

- Windows

## Installation

1. Download [install.exe](https://github.com/MaciejSzymczak/Sniper-for-Salesforce/tree/main/source/install.exe).
2. Run it on your Windows machine.
3. Log in in your browser (OAuth) or with your Salesforce username, password and security token.

## Demo

▶️ [Watch the demo video](https://github.com/MaciejSzymczak/Sniper-for-Salesforce/blob/main/doc/Sniper.mp4)

> [!NOTE]
> The video was recorded with an older version of Sniper. The current version can also log in with **OAuth** (in your browser, with MFA / SSO, no password or security token needed); the video does not show this yet.

## Contact

💼 [Maciej Szymczak on LinkedIn](https://www.linkedin.com/in/maciej-szymczak-a818a011/)

---

<p align="center">Enjoy it! 🚀</p>
