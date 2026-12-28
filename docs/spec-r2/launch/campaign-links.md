# Campaign link labels (not created)

Separate labels for social, clubs and school presentations so App Store Connect can count where
product-page views and first-time downloads came from. Nothing here has been created or published.
No new tracking: these are Apple's own campaign tokens, reported in aggregate in App Store Connect
(Analytics → Sources / Campaigns); no SDK, no cookie, no identifier in the app or on the site.

## Format

App Store Connect → Analytics → Campaigns → "Generate Campaign Link" (founder; needs the provider
token from that page):

```
https://apps.apple.com/app/apple-store/id6773192313?pt=<PROVIDER_TOKEN>&ct=<CAMPAIGN_TOKEN>&mt=8
```

- `ct` = one of the labels below (lowercase, hyphens, ≤ 40 characters).
- Do not route these through `trymercurius.com/get`: that redirect (`marketing/_redirects:23`) points
  at the plain store URL and drops `ct`. If short links are wanted, add one site redirect per label in
  a site PR (e.g. `/go/club-demo → <campaign link> 302`), after launch.
- Apple only attributes visitors who reach the product page through the link (and only some of them;
  the counts are partial and delayed). Read them as "at least", never as the full source split.

## Labels

| Channel | `ct` label | Use |
|---|---|---|
| Social | `social-video-a-answer` | Video A (photo → answer → Merc asks → hint) posts |
| Social | `social-video-b-practice` | Video B (saved topics → practice test) posts |
| Social | `social-post-weekly` | the four-post weekly rotation (`launch-checklist.md`), link in bio |
| Social | `social-ap-review-2027` | April–May AP review campaign posts |
| Clubs | `club-mayo-ai-literacy` | the club's own channels, posters, QR at club meetings |
| Clubs | `club-chapter-<short-name>` | one per chapter (e.g. `club-chapter-north`), only names the chapter, never a student |
| Clubs | `club-demo-<yyyymm>` | a club demo session (e.g. `club-demo-202701`) |
| School presentations | `school-pres-<school-code>-<yyyymm>` | one per presentation; `<school-code>` is a short code you keep in your own notes, not the school's name if the slide deck is shared publicly |
| School presentations | `school-pilot-2027` | the pilot invitation sheet for the 30–50 opted-in students |
| Website | `site-home` | the site's "Try a question" button, if you want site traffic separated (optional) |

Video A vs B comparison (spec §10 "Compare the two video messages on comparable audiences"): post
both to the same account in alternating weeks or as a paired post on the same day and time, same
caption length, same hashtags; compare product-page views and first-time downloads per label over the
same number of days. Report the counts side by side; do not claim one "won" from a small difference.
