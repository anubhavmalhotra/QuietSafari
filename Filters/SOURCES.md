# Filter sources and licenses

The shipped `ads.txt` and `privacy.txt` seed lists are independently authored for this project; they are not snapshots of EasyList or EasyPrivacy. `update_rules.py` can fetch and conservatively translate:

- EasyList: https://easylist.to/easylist/easylist.txt
- EasyPrivacy: https://easylist.to/easylist/easyprivacy.txt

Copyright: The EasyList authors (https://easylist.to/). The lists are dual licensed GPL-3.0-or-later or Creative Commons Attribution-ShareAlike 3.0 Unported or later. This project chooses CC BY-SA 3.0 for downloaded lists and adaptations (including generated JSON containing their rules): https://creativecommons.org/licenses/by-sa/3.0/legalcode. Source: https://easylist.to/pages/licence.html. Updates retain raw files in `Filters/cache`, their hash and source URL in `App/rules-metadata.json`. Redistribution of downloaded/adapted rules must retain attribution, modification notice, and applicable share-alike licensing. The app code and independently authored seed lists are provided under MIT (see LICENSE).

Modification: `tools/update_rules.py` translates only representable network rules, omits unsupported syntax and exceptions conservatively, deduplicates and adds explicit user site exceptions. It does not claim upstream equivalence. Each generated file includes the independent seed (plus optional upstream and custom rules), and its corresponding metadata identifies source and date. Do not treat a downloaded filter as code: only validated rules in the documented Safari JSON schema are emitted.
