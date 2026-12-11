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
- A Salesforce user with **API Enabled**

> [!IMPORTANT]
> **Your Salesforce user requires the permission "Use Any API Client".**
> Without it, login with username, password and security token is blocked.
> Assign it through a permission set: Setup → Permission Sets → System Permissions → **Use Any API Client**.

## Installation

1. Download [install.exe](https://github.com/MaciejSzymczak/Sniper-for-Salesforce/tree/main/source/install.exe).
2. Run it on your Windows machine.
3. Log in with your Salesforce username, password and security token.

## Demo

▶️ [Watch the demo video](https://github.com/MaciejSzymczak/Sniper-for-Salesforce/blob/main/doc/Sniper.mp4)

## Contact

💼 [Maciej Szymczak on LinkedIn](https://www.linkedin.com/in/maciej-szymczak-a818a011/)

---

<p align="center">Enjoy it! 🚀</p>
