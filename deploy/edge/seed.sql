-- Initial role and permission seed derived from existing shared enums.
INSERT INTO public."Permission"(id,key,description) VALUES ('cfc3901c67be8b87c73e1529b','platform:settings:manage','Permission platform:settings:manage');
INSERT INTO public."Permission"(id,key,description) VALUES ('cad411157513f761d826277d9','admin:roles:assign','Permission admin:roles:assign');
INSERT INTO public."Permission"(id,key,description) VALUES ('c8e34a4682a05dda57e00c6d7','audit:logs:read','Permission audit:logs:read');
INSERT INTO public."Permission"(id,key,description) VALUES ('c4c07faba0af9cdfb27f8d18c','user:manage','Permission user:manage');
INSERT INTO public."Permission"(id,key,description) VALUES ('c6401c6962d4287cb865fa01a','category:manage','Permission category:manage');
INSERT INTO public."Permission"(id,key,description) VALUES ('c30c068c4cadb677020f5ecf8','competition:create','Permission competition:create');
INSERT INTO public."Permission"(id,key,description) VALUES ('cab80640bceee0333707c2623','competition:manage','Permission competition:manage');
INSERT INTO public."Permission"(id,key,description) VALUES ('cef2c938326351b6acc1912aa','competition:transition','Permission competition:transition');
INSERT INTO public."Permission"(id,key,description) VALUES ('cdd1f9eb8313c41c90527ef58','announcement:publish','Permission announcement:publish');
INSERT INTO public."Permission"(id,key,description) VALUES ('cbb127044ff4cf65029b58933','challenge:create','Permission challenge:create');
INSERT INTO public."Permission"(id,key,description) VALUES ('c267063c93fecb1f88beac649','challenge:edit','Permission challenge:edit');
INSERT INTO public."Permission"(id,key,description) VALUES ('c9578a5389d8676b8f61439f7','challenge:publish','Permission challenge:publish');
INSERT INTO public."Permission"(id,key,description) VALUES ('c3ca1972c9e081f492f6ac63c','challenge:flag:configure','Permission challenge:flag:configure');
INSERT INTO public."Permission"(id,key,description) VALUES ('c95b728118780efa9661b3796','submission:inspect','Permission submission:inspect');
INSERT INTO public."Permission"(id,key,description) VALUES ('c260008f41ba92b80ee74316e','score:adjust','Permission score:adjust');
INSERT INTO public."Permission"(id,key,description) VALUES ('c5e00a58eb1c575fc35fdf537','report:moderate','Permission report:moderate');
INSERT INTO public."Permission"(id,key,description) VALUES ('c1a162c4e2de4af4227ec3a5a','achievement:manage','Permission achievement:manage');
INSERT INTO public."Permission"(id,key,description) VALUES ('cdc9ccac47f85ef20afc8a408','analytics:export','Permission analytics:export');
INSERT INTO public."Permission"(id,key,description) VALUES ('ce005fb968d26eb6a150bed17','team:manage:own','Permission team:manage:own');
INSERT INTO public."Permission"(id,key,description) VALUES ('ca8d13f80caa390bdde16df4c','arena:participate','Permission arena:participate');
INSERT INTO public."Permission"(id,key,description) VALUES ('c05575124280ac0638ff72562','report:submit','Permission report:submit');
INSERT INTO public."Role"(id,name,description) VALUES ('c86c1250269a70844b74e641d','SUPER_ADMIN','Complete platform authority, settings, and administrator management');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cfc3901c67be8b87c73e1529b');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cad411157513f761d826277d9');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c8e34a4682a05dda57e00c6d7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c4c07faba0af9cdfb27f8d18c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c6401c6962d4287cb865fa01a');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c30c068c4cadb677020f5ecf8');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cab80640bceee0333707c2623');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cef2c938326351b6acc1912aa');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cdd1f9eb8313c41c90527ef58');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cbb127044ff4cf65029b58933');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c267063c93fecb1f88beac649');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c9578a5389d8676b8f61439f7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c3ca1972c9e081f492f6ac63c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c95b728118780efa9661b3796');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c260008f41ba92b80ee74316e');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c5e00a58eb1c575fc35fdf537');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c1a162c4e2de4af4227ec3a5a');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','cdc9ccac47f85ef20afc8a408');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','ce005fb968d26eb6a150bed17');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c86c1250269a70844b74e641d','c05575124280ac0638ff72562');
INSERT INTO public."Role"(id,name,description) VALUES ('c13835c0acf3ccf3106964d47','PLATFORM_ADMIN','Manage users, categories, challenges, competitions, and analytics');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','cad411157513f761d826277d9');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c8e34a4682a05dda57e00c6d7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c4c07faba0af9cdfb27f8d18c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c6401c6962d4287cb865fa01a');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c30c068c4cadb677020f5ecf8');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','cab80640bceee0333707c2623');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','cef2c938326351b6acc1912aa');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','cdd1f9eb8313c41c90527ef58');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','cbb127044ff4cf65029b58933');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c267063c93fecb1f88beac649');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c9578a5389d8676b8f61439f7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c3ca1972c9e081f492f6ac63c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c95b728118780efa9661b3796');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c260008f41ba92b80ee74316e');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c5e00a58eb1c575fc35fdf537');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c1a162c4e2de4af4227ec3a5a');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','cdc9ccac47f85ef20afc8a408');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','ce005fb968d26eb6a150bed17');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c13835c0acf3ccf3106964d47','c05575124280ac0638ff72562');
INSERT INTO public."Role"(id,name,description) VALUES ('c8fba15ee0ccfdd1879013a51','COMPETITION_ORGANIZER','Create and manage competitions, schedules, challenges, and announcements');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c30c068c4cadb677020f5ecf8');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','cab80640bceee0333707c2623');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','cef2c938326351b6acc1912aa');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','cdd1f9eb8313c41c90527ef58');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','cbb127044ff4cf65029b58933');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c267063c93fecb1f88beac649');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c9578a5389d8676b8f61439f7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c3ca1972c9e081f492f6ac63c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c95b728118780efa9661b3796');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c260008f41ba92b80ee74316e');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c5e00a58eb1c575fc35fdf537');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c1a162c4e2de4af4227ec3a5a');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','cdc9ccac47f85ef20afc8a408');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','ce005fb968d26eb6a150bed17');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fba15ee0ccfdd1879013a51','c05575124280ac0638ff72562');
INSERT INTO public."Role"(id,name,description) VALUES ('c4981f548cf8bb5987618aa59','CHALLENGE_AUTHOR','Author, test, and publish assigned Jeopardy challenges and attachments');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','cbb127044ff4cf65029b58933');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','c267063c93fecb1f88beac649');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','c9578a5389d8676b8f61439f7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','c3ca1972c9e081f492f6ac63c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','ce005fb968d26eb6a150bed17');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c4981f548cf8bb5987618aa59','c05575124280ac0638ff72562');
INSERT INTO public."Role"(id,name,description) VALUES ('c8fac6e323bfd31117065e317','MODERATOR','Review incident reports, suspicious submissions, and enforce account bans');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','c8e34a4682a05dda57e00c6d7');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','c4c07faba0af9cdfb27f8d18c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','c95b728118780efa9661b3796');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','c5e00a58eb1c575fc35fdf537');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','ce005fb968d26eb6a150bed17');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c8fac6e323bfd31117065e317','c05575124280ac0638ff72562');
INSERT INTO public."Role"(id,name,description) VALUES ('c6a9aa7f25b05bbe8d5103913','TEAM_CAPTAIN','Manage team membership, invitations, and roster details');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c6a9aa7f25b05bbe8d5103913','ce005fb968d26eb6a150bed17');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c6a9aa7f25b05bbe8d5103913','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('c6a9aa7f25b05bbe8d5103913','c05575124280ac0638ff72562');
INSERT INTO public."Role"(id,name,description) VALUES ('cd7ec2e6e33651f278284eb6b','PARTICIPANT','Compete in competitions, solve challenges, submit flags, and join teams');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('cd7ec2e6e33651f278284eb6b','ca8d13f80caa390bdde16df4c');
INSERT INTO public."RolePermission"("roleId","permissionId") VALUES ('cd7ec2e6e33651f278284eb6b','c05575124280ac0638ff72562');
INSERT INTO public."PlatformSettings"(id,"updatedAt") VALUES ('default',timezone('UTC',now()));
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c6ffe8f4ddeec654f0ef4a4d1','web-exploitation','Web Exploitation','HTTP, auth bypass, injection, SSRF, and client/server web security',1);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c5e02cc3c17bb41827f71f124','cryptography','Cryptography','Classical, symmetric, asymmetric, and protocol cryptanalysis',2);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('cfa1880502b0fb8b8e1e91b47','digital-forensics','Digital Forensics','Packet captures, disk/memory images, file carving, and metadata analysis',3);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c27b10b993f640dd9aea2e00b','osint','OSINT','Open-source intelligence gathering and attribution',4);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c86c1b1c994ebb92a9c91e3b7','reverse-engineering','Reverse Engineering','Static and dynamic analysis of compiled binaries and bytecode',5);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('cafba9a3bc94d0a92157bd233','binary-exploitation','Binary Exploitation','Memory corruption, ROP, heap exploitation, and binary analysis',6);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c65b6c6ff25676ca37bd02b96','miscellaneous','Miscellaneous','Scripting, encodings, esolangs, and cross-domain puzzles',7);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c822a484d83c20943a98cfee4','network-security','Network Security','Protocol inspection, traffic analysis, and routing security',8);
INSERT INTO public."Category"(id,"slug","name","description","sortOrder") VALUES ('c804c68cb275d2b71cbb486eb','ai-and-machine-learning','AI and Machine Learning','Model extraction, adversarial inputs, and prompt/ML security',9);
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('ce7258562b793e9bf6cd0dbb2','FIRST_BLOOD','First Blood','First valid solve of any challenge','FIRST_BLOOD',1,'GOLD','HEX_BLOOD',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('c58cc9cdfb59787d126f8f97a','FIRST_SOLVE','First Solve','Solve your first challenge on StrawLabs','TOTAL_SOLVES',1,'BRONZE','HEX_SPARK',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('c7327a76d80a2b97976b24210','FIVE_SOLVES','Five Solves','Solve 5 distinct challenges','TOTAL_SOLVES',5,'BRONZE','HEX_CORE',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('cdf55bcebf9c24be39356e6c0','TEN_SOLVES','Ten Solves','Solve 10 distinct challenges','TOTAL_SOLVES',10,'SILVER','HEX_CORE',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('ca74f01bb220e847b4d9cac4c','TWENTY_FIVE_SOLVES','Quarter Century','Solve 25 distinct challenges','TOTAL_SOLVES',25,'SILVER','HEX_SHIELD',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('c4f2d571c65936d340f35421d','FIFTY_SOLVES','Fifty Solves','Solve 50 distinct challenges','TOTAL_SOLVES',50,'GOLD','HEX_SHIELD',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('c65c7cbeeef99bde48809b336','HUNDRED_SOLVES','Centurion','Solve 100 distinct challenges','TOTAL_SOLVES',100,'APEX','HEX_CROWN',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('c6eb52a6b4b1a9b4805da555e','WEB_SPECIALIST','Web Specialist','Solve 3 Web Exploitation challenges','CATEGORY_SOLVES:web-exploitation',3,'SILVER','HEX_WEB',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('ca3d883f94168e833836c78b2','CRYPTO_EXPLORER','Cryptography Explorer','Solve 3 Cryptography challenges','CATEGORY_SOLVES:cryptography',3,'SILVER','HEX_CRYPTO',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('c580493d2fc77680968078f9b','FORENSICS_INVESTIGATOR','Forensics Investigator','Solve 3 Digital Forensics challenges','CATEGORY_SOLVES:digital-forensics',3,'SILVER','HEX_FORENSICS',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('cc78fe56ee53dab0852d053ba','COMPETITION_PARTICIPANT','Competition Participant','Participate in a StrawLabs competition','COMPETITION_PARTICIPATION',1,'BRONZE','HEX_COMP',timezone('UTC',now()));
INSERT INTO public."Achievement"(id,"code","name","description","ruleType","threshold","tier","iconKey","updatedAt") VALUES ('ce5f5b3e54c488634e4d23ae4','COMPETITION_CHAMPION','Competition Champion','Finish Rank #1 in a completed competition','COMPETITION_CHAMPION',1,'APEX','HEX_CROWN',timezone('UTC',now()));
INSERT INTO public."SitePage"(id,"slug","title","content","sortOrder","updatedAt") VALUES ('c19e8682a6ef42f7191dcba9d','rules','Rules & Guidelines','## 01 Fair Play & Flag Integrity
- Sharing flags, solution write-ups, or unlocked hints across competing individuals or teams during an active competition is strictly prohibited.
- Participants may not register or compete on multiple teams within the same competition.
- Attempted brute-forcing of flag submission endpoints is rate-limited and audited.

## 02 Platform Scope & Infrastructure
- All StrawLabs challenges use the static Jeopardy downloadable-artifact format. Solve challenges locally on your own workstation.
- Do not run automated scanners, denial-of-service traffic, or exploitation payloads against StrawLabs web servers, APIs, or other participants.
- If you discover a platform vulnerability, submit a report via the Contact page under Security Disclosure.

## 03 Teams, Eligibility & Roster Locks
- Competitions enforce configured participation modes (INDIVIDUAL, TEAM, or HYBRID) and team size bounds.
- When roster locking is enabled, team memberships cannot be altered once a competition transitions to LIVE.
- Challenge Authors and Competition Organizers cannot earn scored solves on challenges or competitions they author or manage.

## 04 Scoring, Hints & Tie-Breaking
- Dynamic challenges decay quadratically from initialPoints toward minPoints as solve counts increase, according to competition policy.
- First Blood awards bonus points (when enabled) exclusively to the first eligible solver.
- Hint penalties deduct atomically at unlock time and cap at remaining challenge points unless negative scores are explicitly configured.
- Leaderboard ties break by: (1) higher total score, (2) more solved challenges, (3) earlier last solve timestamp.',1,timezone('UTC',now()));
INSERT INTO public."SitePage"(id,"slug","title","content","sortOrder","updatedAt") VALUES ('c483a46204d1aea4206ba2995','about','About StrawLabs','StrawLabs is an independent Jeopardy-style Capture The Flag platform built for secure software development practice.

## Designed for Integrity
- **Static Jeopardy Model:** Participants download verified artifacts and solve challenges locally.
- **Transactional Scoring:** Solves, First Blood bonuses, and hint penalties are recorded as immutable score transactions.
- **Security Defenses:** Supabase-managed credentials, HTTP-only revocable sessions, CSRF verification, keyed flag protection, and backend-enforced RBAC.

## Get Started
- Browse competitions and challenges.
- Read the rules before competing.
- Report issues through the Contact page.',2,timezone('UTC',now()));
INSERT INTO public."SitePage"(id,"slug","title","content","sortOrder","updatedAt") VALUES ('c0c108c63ea72e01ebb8d941a','faq','FAQ','## General
### What is StrawLabs?
StrawLabs is a Jeopardy-style Capture The Flag (CTF) platform for security learning and competition.

### How do I participate?
Create an account, join a competition (if required), open challenges, download artifacts, solve locally, and submit flags.

## Challenges & Scoring
### Why did my points change?
Dynamic challenges can be rescored based on competition scoring policy. Hint unlocks may deduct points.

### What is First Blood?
The first eligible solve on a challenge can receive a First Blood bonus when enabled.

## Support
### I found a platform bug or security issue.
Use the Contact page and report it responsibly.',3,timezone('UTC',now()));
