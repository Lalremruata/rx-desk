# 9. Reports

[← Contents](README.md)

**Who can see reports:** Owner and Pharmacist (permission *See sales register and reports*).

## Sales register

The Sales register has **one row per item sold**. Use it to look up any sale, check totals, and
export for your accountant or GST filing. It opens on **This month**.

![The Sales register grouped by day](images/08-sales-register.png)

### Saved reports (one click)

| Report | What it shows |
|---|---|
| **Daily sales** | This month, one row per day |
| **Top sellers this month** | Medicines by units sold |
| **GST summary by HSN (last month)** | Last month by HSN code and GST rate: what you need for GST returns |
| **Schedule H / H1 register** | Every H / H1 sale this month: date, bill no, patient, patient no., doctor, medicine, batch, qty. Returns show as a minus qty under the credit note number |
| **Schedule H1 register** | H1 sales only, with the doctor's reg. no. and address (see [Reports for the Medical Officer](#reports-for-the-medical-officer)) |
| **Monthly stock statement** | Opening, received, issued and closing stock for each medicine (see below) |
| **Expiry / near-expiry list** | Expired batches, and batches expiring soon (see below) |
| **Maker-wise sales (FY)** | This financial year by manufacturer |
| **Inventory Management Register (monthly)** | Opens the [consumption register](#inventory-management-register) |
| **GSTR-1 (month)** | The month's outward supplies laid out for the GSTR-1 return (see [GSTR-1](#gstr-1-month)) |

### Choose the dates

**Today**, **Yesterday**, **Last 7 days**, **This month**, **Last month**, **This FY** (from
1 April), or **Custom** (pick from and to).

### Filters

- **Search:** medicine, salt, batch, bill no. or customer
- **Maker**, **Category**
- **Schedule:** **All**, **H + H1**, **H only**, **H1 only**, **Non-Rx**
- **Payment:** All, Cash, UPI, Card, Credit
- **Doctor:** a doctor, or **(No prescription)**
- **Clear filters** resets them all.

### Group by

**No grouping (item lines)**, or group by **Day**, **Medicine**, **Maker**, **Category**,
**HSN + rate**, **GST rate**, **Payment** or **Doctor**. Grouped views show **Bills · Units ·
Gross · Taxable · GST · Net · Share**.

### Totals

The **Totals for the filtered sales** bar always covers *everything* that matches, not just the
page on screen: **BILLS · UNITS · GROSS · DISCOUNT · TAXABLE · CGST · SGST · NET**.

- Returns appear on the day they were made, as negative lines. Totals are net of returns.
- Cancelled bills are left out.
- The register uses the medicine name, price and GST rate *as they were on the bill*, so later
  price changes don't alter old reports.

### Lines view

**Date · time · Bill no · Medicine · Maker · Batch · Qty · MRP · Disc · Taxable · GST% · Net**.
Click **Bill no** to open the bill. 50 lines per page, with **‹ Prev** / **Next ›** to move
between pages.

### PDF and Export Excel

**PDF** and **Export Excel** save exactly what's on screen, with the same filters and grouping.
Both files have:

- a header with the store name, address, drug licence numbers, GSTIN, date range and who made the report
- a totals row

In the Excel file, amounts are real numbers (`1,234.50`) and dates are real dates, so you can
sort and add them up. For a GST return, open **GST summary by HSN (last month)** and export it.

> **Keep the Schedule H / H1 register.** RxDesk never deletes sales records. Check the current
> Drugs and Cosmetics Rules for how long these records must be kept (H1 is commonly 3 years), and
> export or back up accordingly.

---

## GSTR-1 (month)

**Sales register › GSTR-1 (month)** builds the month's GSTR-1 tables from your bills and saves them as
an Excel workbook for your accountant.

1. It opens on **last month**. Use **‹** and **›** for another month.
2. Check the totals:
   - **B2B invoices (b2b)**: bills with a buyer GSTIN, per bill and GST rate.
   - **B2C, net of returns (b2cs)**: all other bills per GST rate, less their returns.
   - **Credit notes to registered buyers (cdnr)**: returns against B2B bills.
   - **Net taxable value**: matches the Sales register's taxable value for the month.
   - **HSN summary**, and the **documents issued** (first and last invoice and credit-note
     numbers, how many, how many cancelled).
3. Press **Export Excel**. The workbook has a summary sheet, then **b2b**, **b2cs**, **cdnr**,
   **hsn(b2b)**, **hsn(b2c)** and **docs** sheets, with the GST offline tool's headings.

- Quantities in the HSN sheets are in packs (strips, bottles), with the UQC from
  **Settings › Billing & tax › UQC for GST returns** (NOS unless changed).
- Cancelled bills are left out of the tables but counted in **docs**. Bills of supply (when the
  store wasn't GST registered) are left out.
- **Check the workbook with your accountant before filing.** The GST portal's templates change
  from time to time.

![GSTR-1 for October with the totals per table](images/09-gstr1.png)

## Inventory Management Register

The monthly consumption register, laid out like your Excel sheet. Open it from **Inventory ›
Consumption register**, or from the saved reports in the Sales register.

It shows, for each medicine, how much was sold on each day of the month and works out how much
stock to keep.

- **‹** / **›** change the month. **Find a medicine…** searches.
- **Medicines:** **Sold this month** or **All medicines**.
- Quantities are tablets for medicines sold loose, otherwise packs. Returns are taken off.

![The Inventory Management Register](images/08-consumption.png)

### The columns

| Column | How it's worked out |
|---|---|
| **1 … 31** | Quantity sold each day (blank = no sales) |
| **Total** | All days added up |
| **Avg/day** | Total ÷ the number of days *with* sales, as in your sheet |
| **Max/day** | The busiest day |
| **Reorder** | Max/day × maximum lead time |
| **Min stock** | Reorder − Avg/day × average lead time |
| **Buffer** | (Max/day − Avg/day) × average lead time |
| **Stock now** | Saleable stock today |
| **Reorder now** | The reorder level currently set on the medicine |
| **Suggested** | This month's reorder level converted to packs (rounded up) |

The lead times (how long a stockist takes to deliver) are set in **Settings › Inventory ›
Stockist lead time**. Average is 1 day and maximum is 2 days unless changed.

**Example.** A tablet sold loose (10 per strip) sold 4 tabs on the 1st, 6 on the 3rd and 2 on the
10th. With lead times of 1 (average) and 2 (maximum):

- Total = 12, Avg/day = 12 ÷ 3 days = **4**, Max/day = **6**
- Reorder = 6 × 2 = **12** tabs
- Min stock = 12 − 4 × 1 = **8** tabs
- Buffer = (6 − 4) × 1 = **2** tabs
- Suggested = 12 tabs ÷ 10 per strip, rounded up = **2** strips

### Apply the suggested reorder levels

**Who:** Owner and Pharmacist (*Change stock, prices and batches*).

1. Tick the medicines you want, or tick the box at the top for every suggestion on the page.
2. Press **Apply N reorder levels**, then **Apply** to confirm.

Low-stock alerts then use the new levels. You can still change any of them later in Inventory.

For a past month, **Stock now** becomes **Closing**: the stock at the end of that month.

### Export

**Excel** saves the month in your sheet's layout: a header with the lead times, store and
month, then S.No · Name of Medicine · days 1–31 · the six figures, with a day-totals row.
**PDF** prints the same on landscape A4, with signature lines at the end.

---

## Reports for the Medical Officer

These reports are made to be printed, signed and handed to the Medical Officer. Each one has
two buttons, **PDF** and **Excel**. Every report has:

- a header: store name, address, drug licence numbers (20B / 21B), GSTIN, the period, and who made the report
- page numbers on every PDF page
- signature lines at the end: **Pharmacist** (with the name and reg. no. from Settings › Store
  profile), **Medical Officer** and **Date**

Fill in the store's address and licence numbers in **Settings › Store profile** first.

Open them from the saved reports at the top of the Sales register.

### Monthly stock statement

One row per medicine that had stock, or any movement, in the month:

| Column | What it counts |
|---|---|
| **Opening** | Stock on the 1st |
| **Received** | Stock received from stockists, and opening stock of new medicines |
| **Issued** | Sold, less bills that were cancelled |
| **Returned by patients** | Sales returns put back on the shelf |
| **Returned to stockist** | Sent back to stockists (shown only when there were any) |
| **Damaged / written off** | Damaged returns and stock counted short |
| **Added on count** | Stock counted over |
| **Repacked** | Changes to tablets per strip (shown only when there were any) |
| **Closing** | Stock at the end of the month |

Opening + Received − Issued + Returned − Returned to stockist − Damaged + Added = **Closing**.
For this month, Closing is the stock you have now.

Quantities are tablets for medicines sold loose, otherwise strips / packs. The **Unit** column
in the PDF and Excel says which. Use **‹** **›** to change the month and **Find a medicine…** to
search.

### Expiry / near-expiry list

Every batch with stock that has **expired**, or expires within **1**, **3** or **6** months
(it opens on the window from Settings › Inventory). Soonest first. It shows the batch, expiry,
quantity, value at MRP and at purchase rate (where known), and a status: *Expired*, *Expires
this month* or *Expires in N months*. The header of the PDF / Excel also gives the value of the
expired stock at MRP. Hidden medicines are included, since their stock is still on the shelf.

### Schedule H1 register

Every **Schedule H1** sale in the period, oldest first, apart from Schedule H:

**Date · Bill no · Patient · Patient no. · Prescriber · Reg. no. · Prescriber address · Medicine ·
Batch · Qty supplied** (e.g. *2 strips*, *5 tabs*).

Returns show as a minus quantity under the credit note number. The doctor's reg. no. and address
come from the bill (see [Billing](02-billing.md)); bills made before this version show them
blank.

> **Check the rules.** RxDesk follows the common reading of the Drugs and Cosmetics Rules for
> the H1 register (prescriber's name and address, patient's name, drug and quantity supplied,
> kept for 3 years). Confirm the current requirements with your State Drugs Control office.
