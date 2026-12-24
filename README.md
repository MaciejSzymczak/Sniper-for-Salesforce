<h1 align="center">🎯 Sniper for Salesforce</h1>
<p align="center"><b>Run Apex code for a series of records, quickly.</b></p>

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

## Example 1

```apex
Approval.lock('0064J000005Qk7cQAC');
Approval.lock('0064J000005Qk7dQAC');
Approval.lock('0064J000005Qk7eQAC');
Approval.lock('0064J000005Qk7fQAC');
Approval.lock('0064J000005Qk7gQAC');
```

Sniper runs each line for you, one after another.

## Example 2: CPQ data fix with the CPQ triggers turned off

The Salesforce CPQ triggers recalculate the quote on every update of a quote line.
For a plain data fix you usually do not want that: turn them off with `SBQQ.TriggerControl.disable()`
and turn them on again in a `finally` block, so they come back even if the update fails.

**Header** (shared code; `:parameter1`, `:parameter2` are the columns of each line):

```apex
SBQQ.TriggerControl.disable();
try {
    update new SBQQ__QuoteLine__c(Id = ':parameter1', SBQQ__Description__c = ':parameter2');
} finally {
    SBQQ.TriggerControl.enable();
}
```

**Lines** (one quote line per line: Id, new description):

```
a0X000000000001AAA,Annual subscription
a0X000000000002AAA,Search credits
a0X000000000003AAA,One-time setup
```

Please mind: only the CPQ package triggers are turned off (your own triggers, flows and validation rules still run),
and the quote is not recalculated. A complete example is in the app: **Examples → 18**.

## Requirements

- Windows
- **Java** (Java 8 or newer is recommended; Java 7 is the minimum). Sniper runs Apex through `java -jar ExecuteAnonymous.jar`,
  and the installer does **not** include Java. Install a Java runtime (for example [Eclipse Temurin](https://adoptium.net/))
  and make sure the `java` command works in a Command Prompt (`java -version`). Without Java, Sniper cannot run any code.

## Installation

1. Install Java, if it is not installed yet (see [Requirements](#requirements)).
2. Download [install.exe](https://github.com/MaciejSzymczak/Sniper-for-Salesforce/tree/main/source/install.exe).
3. Run it on your Windows machine.
4. Log in in your browser (OAuth) or with your Salesforce username, password and security token.

## Demo

▶️ [Watch the demo video](https://github.com/MaciejSzymczak/Sniper-for-Salesforce/blob/main/doc/Sniper.mp4)

> [!NOTE]
> The video was recorded with an older version of Sniper. The current version can also log in with **OAuth** (in your browser, with MFA / SSO, no password or security token needed); the video does not show this yet.

## License

Sniper is released under the [MIT License](LICENSE): you may use, copy, modify and distribute it, also commercially,
as long as the copyright notice and the license text are kept. The software is provided "as is", without warranty.

## Contact

💼 [Maciej Szymczak on LinkedIn](https://www.linkedin.com/in/maciej-szymczak-a818a011/)

💼 [Em Coste on LinkedIn](https://www.linkedin.com/in/emcoste/)

---

<p align="center">Enjoy it! 🚀</p>
