# First steps for the platform admin

The buttons are quoted as the admin app shows them.

## Once
1. Install the admin app and sign in with the admin account (made as described in RUNBOOK, "First admin").
2. Change the temporary password when the app asks.
3. Scan the code with an authenticator app and type the six digits. Without this second step no admin page opens.
4. Open "المزيد", then "الباقات", and add the first plan with its prices.
5. On the billing page set the day of issue, the days to pay and the days of grace.

## A new center
1. Open the centers page and add a center: its name, its code and the username of its owner.
2. The app shows the owner's password **once**. Send it privately; the owner must change it at the first sign-in.
3. Open the center and choose its plan. A center without a plan gets no invoice.
4. The owner then adds subjects, prices, staff, teachers (by Teacher ID) and students, by hand or from an Excel file.
5. Print the cards. Each student activates the account with the center code, the number and the activation code on the card.

## Every week
- "مشاكل المراجعة الليلية" should be empty. If not, see RUNBOOK.
- "طلبات حذف الحسابات": carry out each request within 30 days. The owner of a center can be deleted only after the center is suspended.
- Invoices overdue, on the billing page.

## Forgotten passwords
- Student or teacher or owner: the admin resets it from the list or the center page and passes on the new one.
- Staff: the owner of the center does it.
- The admin's own authenticator is lost: only somebody with access to the Supabase dashboard can remove the factor (Authentication, Users). Keep a second factor on another phone.
