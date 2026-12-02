# Schools Platform

A multi-tenant school management system built for schools in Cameroon. Each school gets its own branded website, its own data and its own staff, parents and teachers, all running on one shared platform.

Works in **English**, **French** or **bilingual** mode. The language follows the school's setting across the whole app.

> **Status:** active development. Live demo: https://school-management-system-cvi.pages.dev/

---

## Why this project

Many schools still run on paper registers, scattered spreadsheets and cash payments with handwritten receipts. Schools Platform puts admissions, fees, results and communication in one secure place, and lets parents follow their child's school life from a phone, including paying fees by Mobile Money.

## Features

**For the school (proprietor, principal, secretary)**
- Public school website with branding (logo, colours, gallery, content) managed from the dashboard
- Admissions: online applications, review, approval and automatic enrolment into a class
- Classes, academic years, students, staff and parent management
- Fees and installments, payment tracking and printable receipts
- Report cards and official documents as PDF, with the school stamp
- Role-based dashboards with live data (no hardcoded figures)

**For teachers**
- Their classes and students, marks entry and class follow-up

**For parents**
- Sign in with email or Google
- See each child's fees, balance, pending and paid installments
- Pay by **MTN / Orange Mobile Money** through Fapshi, with a live status screen that keeps checking the payment, even on a slow network
- Payment history and downloadable PDF receipts

**Platform**
- Multi-tenant: many schools, fully isolated from each other
- Responsive on mobile, tablet and desktop
- Animated, polished interface with restrained colour use

## Roles

| Role | What they do |
|------|--------------|
| `super_admin` | Manages the platform and the schools on it |
| `proprietor` | Owns the school, oversees finances and documents |
| `principal` | Runs the school: academics, staff, approvals |
| `secretary` | Day-to-day administration, admissions, fees |
| `teacher` | Teaches classes, records marks |
| `parent` | Follows children, pays fees |

## Tech stack

| Layer | Technology |
|-------|------------|
| Frontend | Flutter (web), Riverpod, go_router |
| Backend | Supabase: Postgres with Row Level Security, Auth, Storage |
| Server logic | Supabase Edge Functions (Deno / TypeScript) |
| Payments | Fapshi (Mobile Money) |
| Hosting | Cloudflare Pages (built from GitHub) |

## Security

Security is treated as a first priority:

- **Row Level Security** on the database so every school's data stays isolated
- **School validation at sign-in:** a user can only enter the school their profile belongs to
- **Payment amounts are decided on the server,** never trusted from the app
- **Payment results are verified with the payment provider** before anything is marked paid; the webhook body is never trusted on its own
- Idempotent payment updates, so a payment can never be processed twice
- Secrets (payment keys, service keys) live only in Supabase, never in the app or in this repository

## Project structure

```
lib/
  core/            routing, theme, localisation, shared helpers
  features/
    auth/          sign-in, sign-up, Google callback, session checks
    landing/       public school website
    parent/        fees, payments, history, receipts
    teacher/       teacher dashboard
    principal/     principal dashboard
    secretary/     secretary dashboard
    proprietor/    proprietor dashboard
supabase/
  functions/       Edge Functions (payments, webhook, ...)
web/               web entry and static files
```

## Getting started

### Requirements
- Flutter SDK (stable) with web enabled
- A Supabase project
- Supabase CLI (to deploy Edge Functions)

### 1. Clone and install
```bash
git clone <your-repo-url>
cd <your-repo-folder>
flutter pub get
```

### 2. Configure Supabase
Add your **public** project URL and anon key where the app initialises Supabase. Never put a service-role key in the app.

Apply the SQL migrations in your Supabase project, then enable the Google provider under *Authentication > Providers* if you use Google sign-in. Add your site address (for example `https://your-site.pages.dev/**`) to *Authentication > URL Configuration > Redirect URLs*.

### 3. Deploy Edge Functions
```bash
supabase functions deploy initiate-parent-payment
supabase functions deploy verify-parent-payment
supabase functions deploy fapshi-webhook --no-verify-jwt
```
The webhook must be deployed **without** JWT verification because the payment provider cannot send a Supabase token. The function protects itself by re-checking every payment directly with the provider.

### 4. Run locally
```bash
flutter run -d chrome
```

### 5. Deploy
The site is built and hosted on Cloudflare Pages from GitHub. Add a `_redirects` file containing `/* /index.html 200` so page refreshes and sign-in callbacks work.

## Payments flow

1. The parent chooses a child and an installment, then enters a Mobile Money number.
2. The server reads the real amount from the database and asks Fapshi to send a payment request to the phone.
3. The parent approves on their phone.
4. The app keeps checking, and the provider's call (webhook) is double-checked with Fapshi before the payment is marked paid.
5. The parent gets a receipt, and the installment shows as paid.

## Roadmap

- Principal, proprietor and secretary **signatures** on report cards, admission letters and receipts
- SMS notifications
- Email notifications
- AI assistance with per-school usage limits
- Subscription plans per school

## Screenshots

still to come 
## Contributing

This project is under active development. Issues and suggestions are welcome.
## license 
all rights are reserved.

## Author

Built by Takwi Bernard in Cameroon. Contact: bernardtakwi04@gmail.com/ 653781422
