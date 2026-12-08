ALTER FUNCTION public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb) RENAME TO save_sale_draft_base;
REVOKE ALL ON FUNCTION public.save_sale_draft_base(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.save_sale_draft(_id uuid, _customer_id uuid, _customer_name text, _warehouse uuid, _currency_code text, _rate_to_yer numeric, _payment_method text, _affects_drawer boolean, _paid_amount numeric, _discount_yer numeric, _tax_yer numeric, _notes text, _items jsonb, _document_date date DEFAULT NULL::date, _is_backdated boolean DEFAULT false, _backdate_reason text DEFAULT NULL::text, _manual_number text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE invoice_id uuid; doc_date date; dn text;
BEGIN
  doc_date:=coalesce(_document_date,current_date);
  IF doc_date>current_date THEN RAISE EXCEPTION 'لا يمكن تحديد تاريخ مستقبلي للفاتورة'; END IF;
  IF _manual_number IS NOT NULL AND btrim(_manual_number)<>'' THEN dn:=public.next_document_number('sales_invoice',doc_date,_manual_number); END IF;
  invoice_id:=public.save_sale_draft_base(_id,_customer_id,_customer_name,_warehouse,_currency_code,_rate_to_yer,_payment_method,_affects_drawer,_paid_amount,_discount_yer,_tax_yer,_notes,_items);
  UPDATE public.sales_invoices SET document_date=doc_date,is_backdated=coalesce(_is_backdated,false) OR doc_date<>current_date,backdate_reason=nullif(btrim(_backdate_reason),''),display_number=coalesce(dn,display_number) WHERE id=invoice_id;
  RETURN invoice_id;
END $function$;

ALTER FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric) RENAME TO save_print_settings_base;
REVOKE ALL ON FUNCTION public.save_print_settings_base(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.save_print_settings(_document_type text, _paper_size text, _orientation text, _margin_top numeric, _margin_bottom numeric, _margin_left numeric, _margin_right numeric, _font_family text, _font_size numeric, _primary_color text, _secondary_color text, _accent_color text, _show_logo boolean, _show_shop_name boolean, _show_shop_address boolean, _show_shop_phone boolean, _show_customer_info boolean, _show_items_table boolean, _show_totals boolean, _show_tax boolean, _show_discount boolean, _show_payment_method boolean, _show_date_time boolean, _show_qr_code boolean, _show_barcode boolean, _show_footer boolean, _footer_text text, _printer_type text, _copies numeric, _show_cashier_name boolean DEFAULT true, _show_customer_balance boolean DEFAULT false, _show_tasqit boolean DEFAULT false, _marketing_mode text DEFAULT 'footer'::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF _marketing_mode NOT IN('footer','header','none') THEN RAISE EXCEPTION 'وضع التسويق غير صالح'; END IF;
  PERFORM public.save_print_settings_base(_document_type,_paper_size,_orientation,_margin_top,_margin_bottom,_margin_left,_margin_right,_font_family,_font_size,_primary_color,_secondary_color,_accent_color,_show_logo,_show_shop_name,_show_shop_address,_show_shop_phone,_show_customer_info,_show_items_table,_show_totals,_show_tax,_show_discount,_show_payment_method,_show_date_time,_show_qr_code,_show_barcode,_show_footer,_footer_text,_printer_type,_copies);
  UPDATE public.print_settings SET show_cashier_name=coalesce(_show_cashier_name,true),show_customer_balance=coalesce(_show_customer_balance,false),show_tasqit=coalesce(_show_tasqit,false),marketing_mode=coalesce(_marketing_mode,'footer'),updated_at=now() WHERE document_type=_document_type;
END $function$;
NOTIFY pgrst, 'reload schema';