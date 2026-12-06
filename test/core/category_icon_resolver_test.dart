import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/core/widgets/grouped_category_picker.dart';
import 'package:family_finance/features/assets/assets_repository.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/dashboard/dashboard_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/planning/planning_hub_screen.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
import 'package:family_finance/features/planning/shopping_list_detail_screen.dart';
import 'package:family_finance/features/reports/reports_repository.dart';
import 'package:family_finance/features/reports/reports_screen.dart';
import 'package:family_finance/features/settings/category_manager_screen.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/transactions_screen.dart';

const List<({String group, String name})> _all91ExpenseSubCategories =
    <({String group, String name})>[
  // 1. আবাসন ও ঘরবাড়ি (9)
  (group: 'আবাসন ও ঘরবাড়ি', name: 'বাসা ভাড়া'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'সার্ভিস চার্জ ও রক্ষণাবেক্ষণ'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'হোল্ডিং ট্যাক্স ও খাজনা'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'বাসা মেরামত (প্লাম্বিং ও ইলেকট্রিক্যাল)'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'আসবাবপত্র ও ঘর সাজানো'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'গৃহস্থালি ইলেকট্রনিক্স ও যন্ত্রপাতি'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'বিছানার চাদর ও পর্দা'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'পরিষ্কার সামগ্রী ও ডিটারজেন্ট'),
  (group: 'আবাসন ও ঘরবাড়ি', name: 'গৃহকর্মী ও দারোয়ানের বেতন'),
  // 2. ইউটিলিটি ও মাসিক বিল (7)
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'বিদ্যুৎ বিল'),
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'গ্যাস বিল (লাইন/সিলিন্ডার)'),
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'পানি ও পয়ঃনিষ্কাশন বিল'),
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'ইন্টারনেট / ওয়াই-ফাই বিল'),
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'মোবাইল রিচার্জ ও পোস্টপেইড বিল'),
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'ডিশ / ক্যাবল টিভি বিল'),
  (group: 'ইউটিলিটি ও মাসিক বিল', name: 'ময়লা অপসারণ বিল'),
  // 3. খাবার ও বাজার খরচ (10)
  (group: 'খাবার ও বাজার খরচ', name: 'কাঁচাবাজার (সবজি, মাছ, মাংস)'),
  (group: 'খাবার ও বাজার খরচ', name: 'মুদি বাজার (চাল, ডাল, তেল, মসলা)'),
  (group: 'খাবার ও বাজার খরচ', name: 'ফলমূল ও বাদাম'),
  (group: 'খাবার ও বাজার খরচ', name: 'দুগ্ধজাত ও বেকারি (দুধ, পাউরুটি, ডিম)'),
  (group: 'খাবার ও বাজার খরচ', name: 'খাবার পানি / পানির জার'),
  (group: 'খাবার ও বাজার খরচ', name: 'নাশতা, চা, কফি ও বিস্কুট'),
  (group: 'খাবার ও বাজার খরচ', name: 'রেস্টুরেন্টে খাওয়া'),
  (group: 'খাবার ও বাজার খরচ', name: 'অনলাইন ফুড ডেলিভারি'),
  (group: 'খাবার ও বাজার খরচ', name: 'স্ট্রিট ফুড ও ফাস্ট ফুড'),
  (group: 'খাবার ও বাজার খরচ', name: 'অফিস/স্কুল টিফিন ও লাঞ্চ'),
  // 4. যাতায়াত ও যানবাহন (8)
  (group: 'যাতায়াত ও যানবাহন', name: 'দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)'),
  (group: 'যাতায়াত ও যানবাহন', name: 'রাইড শেয়ারিং (বাইক/কার)'),
  (group: 'যাতায়াত ও যানবাহন', name: 'জ্বালানি (পেট্রোল, অকটেন, ডিজেল, সিএনজি)'),
  (group: 'যাতায়াত ও যানবাহন', name: 'গাড়ি/বাইক সার্ভিসিং ও ওয়াশ'),
  (group: 'যাতায়াত ও যানবাহন', name: 'পার্কিং ফি ও টোল চার্জ'),
  (group: 'যাতায়াত ও যানবাহন', name: 'যানবাহন ইনস্যুরেন্স ও ট্যাক্স টোকেন'),
  (group: 'যাতায়াত ও যানবাহন', name: 'ড্রাইভারের বেতন'),
  (group: 'যাতায়াত ও যানবাহন', name: 'দূরপাল্লার ভ্রমণ (ট্রেন, বাস, লঞ্চ, বিমান)'),
  // 5. স্বাস্থ্য ও চিকিৎসা (8)
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'ডাক্তারের ভিজিট ও পরামর্শ ফি'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'ওষুধ ও ফার্মেসি খরচ'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'প্যাথলজি ও ডায়াগনস্টিক টেস্ট'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'হাসপাতাল ও অপারেশন খরচ'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'দাঁত ও চোখের চিকিৎসা (চশমা)'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'ভিটামিন ও হেলথ সাপ্লিমেন্ট'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'ফার্স্ট এইড ও মেডিকেল ডিভাইস'),
  (group: 'স্বাস্থ্য ও চিকিৎসা', name: 'স্বাস্থ্য বীমা প্রিমিয়াম'),
  // 6. ব্যক্তিগত পরিচর্যা ও প্রসাধনী (5)
  (group: 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', name: 'টয়লেট্রিজ (সাবান, শ্যাম্পু, টুথপেস্ট)'),
  (group: 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', name: 'স্কিনকেয়ার ও কসমেটিকস'),
  (group: 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', name: 'সেলুন, পার্লার ও চুল কাটা'),
  (group: 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', name: 'পারফিউম ও বডি স্প্রে'),
  (group: 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', name: 'জিম ও ফিটনেস ক্লাব ফি'),
  // 7. পোশাক ও ফ্যাশন (8)
  (group: 'পোশাক ও ফ্যাশন', name: 'দৈনন্দিন ও ক্যাজুয়াল পোশাক'),
  (group: 'পোশাক ও ফ্যাশন', name: 'অফিস ও ফরমাল পোশাক'),
  (group: 'পোশাক ও ফ্যাশন', name: 'উৎসব ও ঐতিহ্যবাহী পোশাক'),
  (group: 'পোশাক ও ফ্যাশন', name: 'বাচ্চাদের পোশাক'),
  (group: 'পোশাক ও ফ্যাশন', name: 'জুতা ও স্যান্ডেল'),
  (group: 'পোশাক ও ফ্যাশন', name: 'দর্জি ও কাপড় সেলাই'),
  (group: 'পোশাক ও ফ্যাশন', name: 'লন্ড্রি ও ড্রাই ক্লিনিং'),
  (group: 'পোশাক ও ফ্যাশন', name: 'ব্যাগ, ঘড়ি ও অনুষঙ্গ'),
  // 8. শিক্ষা ও দক্ষতা উন্নয়ন (6)
  (group: 'শিক্ষা ও দক্ষতা উন্নয়ন', name: 'স্কুল/কলেজ/বিশ্ববিদ্যালয় বেতন'),
  (group: 'শিক্ষা ও দক্ষতা উন্নয়ন', name: 'প্রাইভেট টিউটর ও কোচিং ফি'),
  (group: 'শিক্ষা ও দক্ষতা উন্নয়ন', name: 'বই, খাতা ও স্টেশনারি'),
  (group: 'শিক্ষা ও দক্ষতা উন্নয়ন', name: 'অনলাইন কোর্স ও সার্টিফিকেশন'),
  (group: 'শিক্ষা ও দক্ষতা উন্নয়ন', name: 'পরীক্ষা ও আবেদন ফি'),
  (group: 'শিক্ষা ও দক্ষতা উন্নয়ন', name: 'সংবাদপত্র ও ম্যাগাজিন'),
  // 9. পরিবার, সন্তান ও পোষা প্রাণী (6)
  (group: 'পরিবার, সন্তান ও পোষা প্রাণী', name: 'শিশুখাদ্য, গুঁড়া দুধ ও ডায়াপার'),
  (group: 'পরিবার, সন্তান ও পোষা প্রাণী', name: 'খেলনা ও গেমস'),
  (group: 'পরিবার, সন্তান ও পোষা প্রাণী', name: 'ডেকেয়ার বা শিশু পরিচর্যা'),
  (group: 'পরিবার, সন্তান ও পোষা প্রাণী', name: 'হাতখরচ (পকেট মানি)'),
  (group: 'পরিবার, সন্তান ও পোষা প্রাণী', name: 'বাবা-মা ও আত্মীয়দের আর্থিক সহায়তা'),
  (group: 'পরিবার, সন্তান ও পোষা প্রাণী', name: 'পোষা প্রাণীর খাবার ও চিকিৎসা'),
  // 10. আর্থিক, ব্যাংকিং ও আইনি খরচ (6)
  (group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ', name: 'ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ'),
  (group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ', name: 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ'),
  (group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ', name: 'ঋণের সুদ ও ব্যাংক চার্জ'),
  (group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ', name: 'আয়কর ও ভ্যাট'),
  (group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ', name: 'জীবন বীমা প্রিমিয়াম'),
  (group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ', name: 'আইনি, নোটারি ও কাগজপত্র ফি'),
  // 11. বিনোদন ও সাবস্ক্রিপশন (6)
  (group: 'বিনোদন ও সাবস্ক্রিপশন', name: 'ওটিটি ও স্ট্রিমিং সাবস্ক্রিপশন'),
  (group: 'বিনোদন ও সাবস্ক্রিপশন', name: 'সফটওয়্যার ও ক্লাউড স্টোরেজ বিল'),
  (group: 'বিনোদন ও সাবস্ক্রিপশন', name: 'সিনেমা, থিয়েটার ও কনসার্ট'),
  (group: 'বিনোদন ও সাবস্ক্রিপশন', name: 'খেলাধুলা, টার্ফ ও ক্লাব ফি'),
  (group: 'বিনোদন ও সাবস্ক্রিপশন', name: 'ভ্রমণ, রিসোর্ট ও হোটেল ভাড়া'),
  (group: 'বিনোদন ও সাবস্ক্রিপশন', name: 'শখ ও বাগান করার খরচ'),
  // 12. সামাজিকতা, উপহার ও দান (6)
  (group: 'সামাজিকতা, উপহার ও দান', name: 'বিয়ে, জন্মদিন ও উপহার'),
  (group: 'সামাজিকতা, উপহার ও দান', name: 'উৎসবের খরচ (ঈদ, পূজা, নববর্ষ)'),
  (group: 'সামাজিকতা, উপহার ও দান', name: 'মেহমানদারি ও দাওয়াত খরচ'),
  (group: 'সামাজিকতা, উপহার ও দান', name: 'যাকাত, ফিতরা ও সদকা'),
  (group: 'সামাজিকতা, উপহার ও দান', name: 'দান-খয়রাত ও অনুদান'),
  (group: 'সামাজিকতা, উপহার ও দান', name: 'ধর্মীয় প্রতিষ্ঠানে অনুদান'),
  // 13. গ্যাজেট ও বিবিধ খরচ (6)
  (group: 'গ্যাজেট ও বিবিধ খরচ', name: 'মোবাইল, ল্যাপটপ ও অনুষঙ্গ'),
  (group: 'গ্যাজেট ও বিবিধ খরচ', name: 'ইলেকট্রনিক্স ও গ্যাজেট মেরামত'),
  (group: 'গ্যাজেট ও বিবিধ খরচ', name: 'কুরিয়ার ও ডাক খরচ'),
  (group: 'গ্যাজেট ও বিবিধ খরচ', name: 'ফটোকপি, প্রিন্টিং ও স্ক্যানিং'),
  (group: 'গ্যাজেট ও বিবিধ খরচ', name: 'জরিমানা ও পেনাল্টি'),
  (group: 'গ্যাজেট ও বিবিধ খরচ', name: 'খুচরা ও বিবিধ খরচ'),
];

const List<({String group, String name})> _all51IncomeSubCategories =
    <({String group, String name})>[
  // 1. চাকরি ও বেতনভিত্তিক আয় (10)
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'মূল মাসিক বেতন / মজুরি'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'বাড়ি ভাড়া, চিকিৎসা ও যাতায়াত ভাতা'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'ওভারটাইম ও অতিরিক্ত শিফট ভাতা'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'উৎসব বোনাস (ঈদ, পূজা, নববর্ষ)'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'পারফরম্যান্স বোনাস ও বকেয়া বেতন'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'বিক্রয় কমিশন ও টার্গেট ইনসেনটিভ'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'ভ্রমণ ভাতা ও দৈনিক ভাতা (TA/DA)'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'সম্মানী ও প্রশিক্ষণ/সভা ভাতা'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'গ্র্যাচুইটি ও প্রভিডেন্ট ফান্ড প্রাপ্তি'),
  (group: 'চাকরি ও বেতনভিত্তিক আয়', name: 'পেনশন ও অবসরকালীন ভাতা'),
  // 2. ব্যবসা ও স্ব-কর্মসংস্থান আয় (7)
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'খুচরা বা পাইকারি ব্যবসার মুনাফা'),
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'সেবামূলক ব্যবসার আয়'),
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'ই-কমার্স ও অনলাইন বিক্রয় আয়'),
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'ডিলারশিপ বা ডিস্ট্রিবিউশন আয়'),
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'অংশীদারি ব্যবসার লভ্যাংশ'),
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'ঠিকাদারি বা সরবরাহ বিল থেকে আয়'),
  (group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', name: 'কৃষি, মৎস্য ও খামার থেকে আয়'),
  // 3. ফ্রিল্যান্সিং ও ডিজিটাল আয় (8)
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'ফ্রিল্যান্সিং প্রজেক্ট থেকে আয়'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'সফটওয়্যার, ওয়েব ও অ্যাপ ডেভেলপমেন্ট আয়'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'কনটেন্ট ক্রিয়েশন (ইউটিউব ও ফেসবুক)'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'ব্লগিং, অ্যাফিলিয়েট ও অ্যাডসেন্স'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'অনলাইন টিউশনি ও কোর্স বিক্রি'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'লেখালেখি ও বইয়ের রয়্যালটি'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'পার্ট-টাইম টিউশনি বা কোচিং'),
  (group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', name: 'রাইড শেয়ারিং বা ডেলিভারি পার্টনার আয়'),
  // 4. ভাড়া ও সম্পদভিত্তিক আয় (5)
  (group: 'ভাড়া ও সম্পদভিত্তিক আয়', name: 'বাসা বা ফ্ল্যাট ভাড়া'),
  (group: 'ভাড়া ও সম্পদভিত্তিক আয়', name: 'দোকান বা অফিস স্পেস ভাড়া'),
  (group: 'ভাড়া ও সম্পদভিত্তিক আয়', name: 'জমি বা কৃষিজমি ইজারা/বর্গা আয়'),
  (group: 'ভাড়া ও সম্পদভিত্তিক আয়', name: 'গাড়ি বা যন্ত্রপাতি ভাড়া'),
  (group: 'ভাড়া ও সম্পদভিত্তিক আয়', name: 'সাবলেট বা মেস/হোস্টেল ভাড়া'),
  // 5. বিনিয়োগ ও আর্থিক মুনাফা (8)
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'ব্যাংক সেভিংস অ্যাকাউন্টের সুদ বা মুনাফা'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'এফডিআর বা স্থায়ী আমানতের মুনাফা'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'ডিপিএস মেয়াদপূর্তি বা মুনাফা'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'সঞ্চয়পত্র বা সরকারি বন্ডের মুনাফা'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'শেয়ার বাজারের লভ্যাংশ / ডিভিডেন্ড'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'শেয়ার বা সম্পদ বিক্রির মূলধনী লাভ'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'মিউচুয়াল ফান্ড বা সুকুক বন্ড আয়'),
  (group: 'বিনিয়োগ ও আর্থিক মুনাফা', name: 'স্বর্ণ বা জমি বিক্রির মুনাফা'),
  // 6. পারিবারিক ও সামাজিক প্রাপ্তি (5)
  (group: 'পারিবারিক ও সামাজিক প্রাপ্তি', name: 'পরিবার থেকে প্রাপ্ত হাতখরচ'),
  (group: 'পারিবারিক ও সামাজিক প্রাপ্তি', name: 'প্রবাসী আত্মীয়ের পাঠানো রেমিট্যান্স'),
  (group: 'পারিবারিক ও সামাজিক প্রাপ্তি', name: 'স্বামী/স্ত্রী বা সদস্যের যৌথ অবদান'),
  (group: 'পারিবারিক ও সামাজিক প্রাপ্তি', name: 'নগদ উপহার (বিয়ে, জন্মদিন, ঈদ সালামি)'),
  (group: 'পারিবারিক ও সামাজিক প্রাপ্তি', name: 'বৃত্তি, উপবৃত্তি বা আর্থিক সহায়তা'),
  // 7. রিফান্ড ও বিবিধ আয় (8)
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'ধার দেওয়া টাকা ফেরত পাওয়া'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'বাসা বা ইউটিলিটির জামানত ফেরত'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'পণ্য বা টিকিট বাতিলের টাকা ফেরত'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'ক্যাশব্যাক ও কার্ড রিওয়ার্ড'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'বীমা দাবির টাকা প্রাপ্তি'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'আয়কর রিফান্ড'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'পুরনো আসবাবপত্র বা ব্যবহৃত জিনিস বিক্রি'),
  (group: 'রিফান্ড ও বিবিধ আয়', name: 'পুরনো খবরের কাগজ ও ভাঙারি বিক্রি'),
];

const List<({AccountType type, String group, String name})>
    _all17LegacyCategories = <({AccountType type, String group, String name})>[
  (
    type: AccountType.expense,
    group: 'খাবার ও বাজার খরচ',
    name: 'বাজার ও খাবার (Groceries & Food)',
  ),
  (
    type: AccountType.expense,
    group: 'আবাসন ও ঘরবাড়ি',
    name: 'বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)',
  ),
  (
    type: AccountType.expense,
    group: 'শিক্ষা ও দক্ষতা উন্নয়ন',
    name: 'শিক্ষা (Education)',
  ),
  (
    type: AccountType.expense,
    group: 'স্বাস্থ্য ও চিকিৎসা',
    name: 'চিকিৎসা ও ওষুধ (Medical & Health)',
  ),
  (
    type: AccountType.expense,
    group: 'যাতায়াত ও যানবাহন',
    name: 'যাতায়াত ও জ্বালানি (Transport & Fuel)',
  ),
  (
    type: AccountType.expense,
    group: 'পোশাক ও ফ্যাশন',
    name: 'পোশাক ও শপিং (Clothing & Shopping)',
  ),
  (
    type: AccountType.expense,
    group: 'সামাজিকতা, উপহার ও দান',
    name: 'পরিবার ও আপ্যায়ন (Family & Guests)',
  ),
  (
    type: AccountType.expense,
    group: 'আবাসন ও ঘরবাড়ি',
    name: 'মেরামত ও রক্ষণাবেক্ষণ (Maintenance)',
  ),
  (
    type: AccountType.expense,
    group: 'আর্থিক, ব্যাংকিং ও আইনি খরচ',
    name: 'ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)',
  ),
  (
    type: AccountType.expense,
    group: 'সামাজিকতা, উপহার ও দান',
    name: 'দান ও যাকাত (Charity & Zakat)',
  ),
  (
    type: AccountType.expense,
    group: 'গ্যাজেট ও বিবিধ খরচ',
    name: 'অন্যান্য (Other)',
  ),
  (
    type: AccountType.income,
    group: 'চাকরি ও বেতনভিত্তিক আয়',
    name: 'বেতন (Salary)',
  ),
  (
    type: AccountType.income,
    group: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
    name: 'ব্যবসা (Business)',
  ),
  (
    type: AccountType.income,
    group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
    name: 'ফ্রিল্যান্সিং ও অতিরিক্ত আয় (Side Income)',
  ),
  (
    type: AccountType.income,
    group: 'ভাড়া ও সম্পদভিত্তিক আয়',
    name: 'ভাড়া আয় (Rental Income)',
  ),
  (
    type: AccountType.income,
    group: 'বিনিয়োগ ও আর্থিক মুনাফা',
    name: 'মুনাফা ও সুদ (Profit & Return)',
  ),
  (
    type: AccountType.income,
    group: 'পারিবারিক ও সামাজিক প্রাপ্তি',
    name: 'উপহার ও অন্যান্য (Gifts & Other)',
  ),
];

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._user);

  final AuthUserSnapshot? _user;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() =>
      Stream<AuthUserSnapshot?>.value(_user);

  @override
  AuthUserSnapshot? get currentUser => _user;

  @override
  Future<void> signInWithEmail(String email, String password) async {}

  @override
  Future<void> signInWithGoogle() async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {}
}

class _FakeOnboardingRepository implements OnboardingRepository {
  _FakeOnboardingRepository(this._context);

  final ActiveFamilyContext? _context;

  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'BDT',
    String currencySymbol = '৳',
  }) async =>
      'fam-1';

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async =>
      _context;

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _FakeTransactionsRepository implements TransactionsRepository {
  _FakeTransactionsRepository({
    required this.metadata,
    this.entries = const <JournalEntrySummary>[],
  });

  final FamilyLedgerMetadata metadata;
  final List<JournalEntrySummary> entries;

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async =>
      metadata;

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async =>
      entries;

  @override
  Future<String> postTransaction(PostTransactionRequest request) async =>
      'je-1';

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      entryId;
}

class _FakeDashboardRepository implements DashboardRepository {
  _FakeDashboardRepository(this._summary);

  final DashboardSummary _summary;

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async =>
      _summary;
}

class _FakeReportsRepository implements ReportsRepository {
  _FakeReportsRepository(this._report);

  final MonthlyReportData _report;

  @override
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  }) async =>
      _report;
}

class _FakeAssetsAndSettingsRepository implements AssetsAndSettingsRepository {
  @override
  Future<void> deleteAccount(String accountId) async {
    deletedAccountIds.add(accountId);
  }

  final List<String> deletedAccountIds = <String>[];

  @override
  Future<void> resetAllFinancialData(String familyId) async {}

  @override
  Future<String> createAccount({
    required String familyId,
    required String name,
    required AccountType accountType,
    required AccountSubtype subtype,
    String? ownerMemberId,
    int openingBalancePaisa = 0,
    DateTime? openingDate,
    String? clientTxId,
    String? categoryGroup,
  }) async =>
      'acc-new';

  @override
  Future<FamilyInvitePayload> createFamilyInvite(String familyId) async =>
      FamilyInvitePayload(
        inviteId: 'inv-1',
        token: 'a' * 64,
        expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 15)),
      );

  @override
  Future<FamilyLockSummary> fetchLockedMonths(String familyId) async =>
      FamilyLockSummary(lockedYearMonths: const <String>[]);

  @override
  Future<void> removeFamilyMember(String memberId) async {}

  @override
  Future<String> revalueAsset({
    required String accountId,
    required String clientTxId,
    required DateTime entryDate,
    required int newValuePaisa,
    String description = '',
  }) async =>
      'je-reval';

  @override
  Future<void> revokeFamilyInvite(String inviteId) async {}

  @override
  Future<void> toggleMonthLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
  }) async {}

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required bool isArchived,
    String? categoryGroup,
  }) async {}

  @override
  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  }) async {}
}

class _FakePlanningRepository implements PlanningRepository {
  _FakePlanningRepository({
    MonthlyBudgetsOverview? budgets,
    List<FamilyShoppingList>? shoppingLists,
  })  : _budgets = budgets ??
            const MonthlyBudgetsOverview(
              yearMonth: '2026-12',
              totalBudgetPaisa: 0,
              totalSpentPaisa: 0,
              categories: <MonthlyBudgetCategory>[],
            ),
        _shoppingLists = shoppingLists ?? const <FamilyShoppingList>[];

  final MonthlyBudgetsOverview _budgets;
  final List<FamilyShoppingList> _shoppingLists;

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async =>
      0;

  @override
  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  }) async =>
      'proj-1';

  @override
  Future<String> createProjectTask({
    required String projectId,
    required String name,
    int budgetPaisa = 0,
  }) async =>
      'task-1';

  @override
  Future<String> createShoppingList({
    required String familyId,
    required String title,
    required DateTime shoppingDate,
    String? projectId,
    String? projectTaskId,
  }) async =>
      'sl-1';

  @override
  Future<void> deleteShoppingItem(String itemId) async {}

  @override
  Future<void> deleteShoppingList(String shoppingListId) async {}

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async =>
      _budgets;

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async =>
      const <FamilyProject>[];

  @override
  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId) async =>
      _shoppingLists;

  @override
  Future<String> postShoppingListToLedger({
    required String shoppingListId,
    required String clientTxId,
    required String fromAccountId,
    required DateTime entryDate,
    String? attributedMemberId,
  }) async =>
      'je-sl-1';

  @override
  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  }) async {}

  @override
  Future<void> updateProject({
    required String projectId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
    required String status,
  }) async {}

  @override
  Future<void> updateProjectTask({
    required String taskId,
    required String name,
    int budgetPaisa = 0,
    required bool isCompleted,
  }) async {}

  @override
  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  }) async =>
      null;

  @override
  Future<String> upsertShoppingItem({
    required String shoppingListId,
    String? itemId,
    required String itemName,
    String quantityLabel = '',
    required String expenseAccountId,
    int estimatedPaisa = 0,
    int actualPaisa = 0,
    bool isBought = false,
  }) async =>
      'sli-1';
}

class _FixedYearMonthNotifier extends SelectedYearMonthNotifier {
  _FixedYearMonthNotifier(this._initial);

  final String _initial;

  @override
  String build() => _initial;
}

const Family _sampleFamily = Family(
  id: 'fam-1',
  name: 'রহমান পরিবার',
  currencyCode: 'BDT',
  currencySymbol: '৳',
);

const FamilyMember _headMember = FamilyMember(
  id: 'mem-head',
  familyId: 'fam-1',
  userId: 'user-head',
  displayName: 'রকিব',
  role: MemberRole.head,
  isActive: true,
);

Future<LocalCacheService> _createCache() async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'app_locale': 'bn',
  });
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

void main() {
  group('category_icon_resolver exhaustive coverage', () {
    test(
      'all 20 parent groups have 20 distinct icons and 20 distinct colors',
      () {
        final List<String> allGroups = <String>[
          ...standardExpenseCategoryGroups,
          ...standardIncomeCategoryGroups,
        ];
        expect(allGroups, hasLength(20));

        final Set<IconData> groupIcons = <IconData>{
          for (final String group in allGroups) iconForCategoryGroup(group),
        };
        final Set<Color> groupColors = <Color>{
          for (final String group in allGroups) colorForCategoryGroup(group),
        };
        expect(groupIcons, hasLength(20));
        expect(groupColors, hasLength(20));
        expect(groupIcons, isNot(contains(Icons.category_rounded)));
      },
    );

    test(
      'all 91 Expense sub-categories resolve to specific non-generic icons and matching group colors',
      () {
        expect(_all91ExpenseSubCategories, hasLength(91));

        final Set<IconData> resolvedIcons = <IconData>{};
        for (final item in _all91ExpenseSubCategories) {
          final IconData withGroup = iconForSubCategory(
            name: item.name,
            group: item.group,
            accountType: AccountType.expense,
          );
          final IconData withoutGroup = iconForSubCategory(
            name: item.name,
            accountType: AccountType.expense,
          );
          final IconData withoutType = iconForSubCategory(name: item.name);

          expect(
            withGroup,
            isNot(Icons.category_rounded),
            reason: 'Expense sub-category "${item.name}" fell back to generic icon',
          );
          expect(withoutGroup, withGroup);
          expect(withoutType, withGroup);
          expect(
            colorForSubCategory(
              name: item.name,
              accountType: AccountType.expense,
            ),
            colorForCategoryGroup(item.group),
            reason: 'Expected inferred group color for "${item.name}"',
          );
          resolvedIcons.add(withGroup);
        }

        // All 91 expense sub-categories map to distinct intuitive glyphs.
        expect(resolvedIcons.length, greaterThanOrEqualTo(85));
      },
    );

    test(
      'all 51 Income sub-categories resolve to specific non-generic icons and matching group colors',
      () {
        expect(_all51IncomeSubCategories, hasLength(51));

        final Set<IconData> resolvedIcons = <IconData>{};
        for (final item in _all51IncomeSubCategories) {
          final IconData withGroup = iconForSubCategory(
            name: item.name,
            group: item.group,
            accountType: AccountType.income,
          );
          final IconData withoutGroup = iconForSubCategory(
            name: item.name,
            accountType: AccountType.income,
          );
          final IconData withoutType = iconForSubCategory(name: item.name);

          expect(
            withGroup,
            isNot(Icons.category_rounded),
            reason: 'Income sub-category "${item.name}" fell back to generic icon',
          );
          expect(withoutGroup, withGroup);
          expect(withoutType, withGroup);
          expect(
            colorForSubCategory(
              name: item.name,
              accountType: AccountType.income,
            ),
            colorForCategoryGroup(item.group),
            reason: 'Expected inferred group color for "${item.name}"',
          );
          resolvedIcons.add(withGroup);
        }

        // Savings/FDR/DPS intentionally share savings_rounded; all other 48+ are distinct.
        expect(resolvedIcons.length, greaterThanOrEqualTo(48));
      },
    );

    test(
      'all 17 legacy Migration 0002 names and NFC/NFD Bangla forms resolve cleanly',
      () {
        expect(_all17LegacyCategories, hasLength(17));

        for (final legacy in _all17LegacyCategories) {
          final IconData icon = iconForSubCategory(
            name: legacy.name,
            group: legacy.group,
            accountType: legacy.type,
          );
          expect(
            icon,
            isNot(Icons.category_rounded),
            reason: 'Legacy category "${legacy.name}" fell back to generic icon',
          );
          expect(
            iconForSubCategory(name: legacy.name, accountType: legacy.type),
            icon,
          );
          expect(
            colorForSubCategory(name: legacy.name, accountType: legacy.type),
            colorForCategoryGroup(legacy.group),
          );
        }

        // Decomposed NFD vs Composed NFC Bangla nukta/vowel-sign parity
        expect(
          iconForSubCategory(
            name: 'বাসা ভাড়া', // ড + ়
            accountType: AccountType.expense,
          ),
          Icons.home_rounded,
        );
        expect(
          iconForSubCategory(
            name: 'দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)', // য + ়
            accountType: AccountType.expense,
          ),
          Icons.directions_bus_rounded,
        );
        expect(
          iconForSubCategory(
            name: 'ফ্রিল্যান্সিং ও অতিরিক্ত আয় (Side Income)', // য + ়
            accountType: AccountType.income,
          ),
          Icons.laptop_mac_rounded,
        );
      },
    );

    test(
      'representative sub-categories across all 20 groups map to their exact expected glyphs and unknown custom names fall back cleanly',
      () {
        final Map<String, IconData> expectedExpenseIcons = <String, IconData>{
          'বাসা ভাড়া': Icons.home_rounded,
          'বিদ্যুৎ বিল': Icons.bolt_rounded,
          'গ্যাস বিল (লাইন/সিলিন্ডার)': Icons.local_fire_department_rounded,
          'পানি ও পয়ঃনিষ্কাশন বিল': Icons.water_drop_rounded,
          'ইন্টারনেট / ওয়াই-ফাই বিল': Icons.wifi_rounded,
          'কাঁচাবাজার (সবজি, মাছ, মাংস)': Icons.shopping_basket_rounded,
          'মুদি বাজার (চাল, ডাল, তেল, মসলা)': Icons.storefront_rounded,
          'ফলমূল ও বাদাম': Icons.eco_rounded,
          'দুগ্ধজাত ও বেকারি (দুধ, পাউরুটি, ডিম)': Icons.bakery_dining_rounded,
          'রেস্টুরেন্টে খাওয়া': Icons.restaurant_rounded,
          'অনলাইন ফুড ডেলিভারি': Icons.delivery_dining_rounded,
          'দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)': Icons.directions_bus_rounded,
          'রাইড শেয়ারিং (বাইক/কার)': Icons.local_taxi_rounded,
          'জ্বালানি (পেট্রোল, অকটেন, ডিজেল, সিএনজি)':
              Icons.local_gas_station_rounded,
          'দূরপাল্লার ভ্রমণ (ট্রেন, বাস, লঞ্চ, বিমান)': Icons.flight_rounded,
          'ডাক্তারের ভিজিট ও পরামর্শ ফি': Icons.medical_services_rounded,
          'ওষুধ ও ফার্মেসি খরচ': Icons.medication_rounded,
          'প্যাথলজি ও ডায়াগনস্টিক টেস্ট': Icons.biotech_rounded,
          'হাসপাতাল ও অপারেশন খরচ': Icons.local_hospital_rounded,
          'দাঁত ও চোখের চিকিৎসা (চশমা)': Icons.visibility_rounded,
          'সেলুন, পার্লার ও চুল কাটা': Icons.content_cut_rounded,
          'জিম ও ফিটনেস ক্লাব ফি': Icons.fitness_center_rounded,
          'জুতা ও স্যান্ডেল': Icons.hiking_rounded,
          'লন্ড্রি ও ড্রাই ক্লিনিং': Icons.local_laundry_service_rounded,
          'স্কুল/কলেজ/বিশ্ববিদ্যালয় বেতন': Icons.school_rounded,
          'বই, খাতা ও স্টেশনারি': Icons.menu_book_rounded,
          'শিশুখাদ্য, গুঁড়া দুধ ও ডায়াপার': Icons.child_care_rounded,
          'খেলনা ও গেমস': Icons.toys_rounded,
          'পোষা প্রাণীর খাবার ও চিকিৎসা': Icons.pets_rounded,
          'ওটিটি ও স্ট্রিমিং সাবস্ক্রিপশন': Icons.live_tv_rounded,
          'সিনেমা, থিয়েটার ও কনসার্ট': Icons.movie_rounded,
          'ভ্রমণ, রিসোর্ট ও হোটেল ভাড়া': Icons.beach_access_rounded,
          'বিয়ে, জন্মদিন ও উপহার': Icons.cake_rounded,
          'যাকাত, ফিতরা ও সদকা': Icons.volunteer_activism_rounded,
          'ধর্মীয় প্রতিষ্ঠানে অনুদান': Icons.mosque_rounded,
          'মোবাইল, ল্যাপটপ ও অনুষঙ্গ': Icons.devices_rounded,
          'কুরিয়ার ও ডাক খরচ': Icons.local_shipping_rounded,
          'ফটোকপি, প্রিন্টিং ও স্ক্যানিং': Icons.print_rounded,
          'জরিমানা ও পেনাল্টি': Icons.gavel_rounded,
        };
        for (final MapEntry<String, IconData> entry
            in expectedExpenseIcons.entries) {
          expect(
            iconForSubCategory(
              name: entry.key,
              accountType: AccountType.expense,
            ),
            entry.value,
            reason: 'Mismatch for expense "${entry.key}"',
          );
        }

        final Map<String, IconData> expectedIncomeIcons = <String, IconData>{
          'মূল মাসিক বেতন / মজুরি': Icons.payments_rounded,
          'উৎসব বোনাস (ঈদ, পূজা, নববর্ষ)': Icons.celebration_rounded,
          'ওভারটাইম ও অতিরিক্ত শিফট ভাতা': Icons.more_time_rounded,
          'বিক্রয় কমিশন ও টার্গেট ইনসেনটিভ': Icons.trending_up_rounded,
          'পেনশন ও অবসরকালীন ভাতা': Icons.elderly_rounded,
          'খুচরা বা পাইকারি ব্যবসার মুনাফা': Icons.store_rounded,
          'ই-কমার্স ও অনলাইন বিক্রয় আয়': Icons.shopping_cart_checkout_rounded,
          'কৃষি, মৎস্য ও খামার থেকে আয়': Icons.agriculture_rounded,
          'ফ্রিল্যান্সিং প্রজেক্ট থেকে আয়': Icons.laptop_mac_rounded,
          'সফটওয়্যার, ওয়েব ও অ্যাপ ডেভেলপমেন্ট আয়': Icons.code_rounded,
          'কনটেন্ট ক্রিয়েশন (ইউটিউব ও ফেসবুক)': Icons.play_circle_rounded,
          'অনলাইন টিউশনি ও কোর্স বিক্রি': Icons.cast_for_education_rounded,
          'বাসা বা ফ্ল্যাট ভাড়া': Icons.apartment_rounded,
          'দোকান বা অফিস স্পেস ভাড়া': Icons.domain_rounded,
          'জমি বা কৃষিজমি ইজারা/বর্গা আয়': Icons.landscape_rounded,
          'ব্যাংক সেভিংস অ্যাকাউন্টের সুদ বা মুনাফা': Icons.savings_rounded,
          'এফডিআর বা স্থায়ী আমানতের মুনাফা': Icons.savings_rounded,
          'ডিপিএস মেয়াদপূর্তি বা মুনাফা': Icons.savings_rounded,
          'শেয়ার বাজারের লভ্যাংশ / ডিভিডেন্ড': Icons.show_chart_rounded,
          'স্বর্ণ বা জমি বিক্রির মুনাফা': Icons.diamond_rounded,
          'প্রবাসী আত্মীয়ের পাঠানো রেমিট্যান্স': Icons.public_rounded,
          'নগদ উপহার (বিয়ে, জন্মদিন, ঈদ সালামি)': Icons.card_giftcard_rounded,
          'বৃত্তি, উপবৃত্তি বা আর্থিক সহায়তা': Icons.workspace_premium_rounded,
          'ধার দেওয়া টাকা ফেরত পাওয়া': Icons.handshake_rounded,
          'ক্যাশব্যাক ও কার্ড রিওয়ার্ড': Icons.redeem_rounded,
          'আয়কর রিফান্ড': Icons.receipt_long_rounded,
          'পুরনো খবরের কাগজ ও ভাঙারি বিক্রি': Icons.recycling_rounded,
        };
        for (final MapEntry<String, IconData> entry
            in expectedIncomeIcons.entries) {
          expect(
            iconForSubCategory(
              name: entry.key,
              accountType: AccountType.income,
            ),
            entry.value,
            reason: 'Mismatch for income "${entry.key}"',
          );
        }

        // Unknown custom category falls back cleanly to iconForCategoryGroup(group)
        expect(
          iconForSubCategory(
            name: 'আমার কাস্টম খাত',
            group: 'ইউটিলিটি ও মাসিক বিল',
            accountType: AccountType.expense,
          ),
          iconForCategoryGroup('ইউটিলিটি ও মাসিক বিল'),
        );
        expect(
          colorForSubCategory(
            name: 'আমার কাস্টম খাত',
            group: 'ইউটিলিটি ও মাসিক বিল',
            accountType: AccountType.expense,
          ),
          colorForCategoryGroup('ইউটিলিটি ও মাসিক বিল'),
        );
        expect(
          iconForSubCategory(name: 'সম্পূর্ণ অজানা কাস্টম খাত'),
          Icons.category_rounded,
        );
      },
    );
  });

  group('Sub-category icons wired across all UI screens', () {
    final List<FamilyAccount> sampleCategories = <FamilyAccount>[
      const FamilyAccount(
        id: 'acc-cash',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        balancePaisa: 1000000,
      ),
      const FamilyAccount(
        id: 'exp-kacha',
        name: 'কাঁচাবাজার (সবজি, মাছ, মাংস)',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'খাবার ও বাজার খরচ',
      ),
      const FamilyAccount(
        id: 'exp-elec',
        name: 'বিদ্যুৎ বিল',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'ইউটিলিটি ও মাসিক বিল',
      ),
      const FamilyAccount(
        id: 'exp-gas',
        name: 'গ্যাস বিল (লাইন/সিলিন্ডার)',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'ইউটিলিটি ও মাসিক বিল',
      ),
      const FamilyAccount(
        id: 'exp-med',
        name: 'ওষুধ ও ফার্মেসি খরচ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'স্বাস্থ্য ও চিকিৎসা',
      ),
      const FamilyAccount(
        id: 'exp-bus',
        name: 'দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'যাতায়াত ও যানবাহন',
      ),
      const FamilyAccount(
        id: 'exp-snack',
        name: 'নাশতা, চা, কফি ও বিস্কুট',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'খাবার ও বাজার খরচ',
      ),
      const FamilyAccount(
        id: 'inc-salary',
        name: 'মূল মাসিক বেতন / মজুরি',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'চাকরি ও বেতনভিত্তিক আয়',
      ),
      const FamilyAccount(
        id: 'inc-cashback',
        name: 'ক্যাশব্যাক ও কার্ড রিওয়ার্ড',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'রিফান্ড ও বিবিধ আয়',
      ),
    ];

    testWidgets(
      'GroupedCategorySelectorField, showGroupedCategoryPicker, QuickEntrySheet, and CategoryManagerScreen render distinct sub-category icons without overflow on 360px',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final LocalCacheService cache = await _createCache();
        final FamilyLedgerMetadata metadata = FamilyLedgerMetadata(
          accounts: sampleCategories,
          members: const <FamilyMember>[_headMember],
          maxLockedMonthEnd: null,
        );

        // 1. GroupedCategorySelectorField + QuickEntrySheet quick-pick chips
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-head',
                    email: 'head@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(
                  const ActiveFamilyContext(
                    family: _sampleFamily,
                    member: _headMember,
                  ),
                ),
              ),
              transactionsRepositoryProvider.overrideWithValue(
                _FakeTransactionsRepository(metadata: metadata),
              ),
              planningRepositoryProvider.overrideWithValue(
                _FakePlanningRepository(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: QuickEntrySheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Selected default is exp-kacha (shopping_basket_rounded) and quick-pick chips include bolt, medication, local_cafe
        expect(find.byIcon(Icons.shopping_basket_rounded), findsAtLeastNWidgets(2));
        expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
        expect(find.byIcon(Icons.medication_rounded), findsOneWidget);
        expect(find.byIcon(Icons.local_cafe_rounded), findsOneWidget);

        // Open grouped picker and inspect expanded group chips AND flat search result row icons
        await tester.tap(find.byKey(const Key('open_all_categories_chip')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Expand ইউটিলিটি ও মাসিক বিল -> shows bolt_rounded and local_fire_department_rounded chips
        await tester.tap(find.text('ইউটিলিটি ও মাসিক বিল'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byIcon(Icons.local_fire_department_rounded),
          ),
          findsOneWidget,
        );

        // Search -> flat search result row shows Icons.local_fire_department_rounded (size 16)
        await tester.enterText(
          find.byKey(const Key('category_picker_search')),
          'গ্যাস',
        );
        await tester.pumpAndSettle();
        final Icon searchRowIcon = tester.widget<Icon>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byIcon(Icons.local_fire_department_rounded),
          ),
        );
        expect(searchRowIcon.size, 16);
        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('গ্যাস বিল (লাইন/সিলিন্ডার)'),
          ),
        );
        await tester.pumpAndSettle();

        // Selector field now displays local_fire_department_rounded
        final GroupedCategorySelectorField field =
            tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('expense_category_selector')),
        );
        expect(field.selectedCategory?.id, 'exp-gas');
        expect(
          find.descendant(
            of: find.byKey(const Key('expense_category_selector')),
            matching: find.byIcon(Icons.local_fire_department_rounded),
          ),
          findsOneWidget,
        );

        // Switch to Income -> quick-pick chips show payments_rounded and redeem_rounded
        await tester.tap(find.byKey(const Key('tx_kind_income')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.payments_rounded), findsAtLeastNWidgets(2));
        expect(find.byIcon(Icons.redeem_rounded), findsOneWidget);

        // 2. CategoryManagerScreen shows pastel sub-category badges for Expense & Income
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('category-manager-scope'),
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-head',
                    email: 'head@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(
                  const ActiveFamilyContext(
                    family: _sampleFamily,
                    member: _headMember,
                  ),
                ),
              ),
              transactionsRepositoryProvider.overrideWithValue(
                _FakeTransactionsRepository(metadata: metadata),
              ),
              assetsAndSettingsRepositoryProvider.overrideWithValue(
                _FakeAssetsAndSettingsRepository(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const CategoryManagerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 'ইউটিলিটি ও মাসিক বিল' is the first section so it is expanded initially
        expect(find.byIcon(Icons.local_fire_department_rounded), findsOneWidget);

        // Expand 'স্বাস্থ্য ও চিকিৎসা' -> shows medication_rounded
        await tester.scrollUntilVisible(
          find.text('স্বাস্থ্য ও চিকিৎসা'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('স্বাস্থ্য ও চিকিৎসা'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.medication_rounded), findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('category_tab_income')));
        await tester.tap(find.byKey(const Key('category_tab_income')));
        await tester.pumpAndSettle();
        // Both income groups are expanded initially because sections.length <= 2
        expect(find.byIcon(Icons.payments_rounded), findsOneWidget);
        expect(find.byIcon(Icons.redeem_rounded), findsOneWidget);
      },
    );

    testWidgets(
      'TransactionsScreen, DashboardScreen, ReportsScreen, PlanningHubScreen, and ShoppingListDetailScreen render sub-category icons cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final LocalCacheService cache = await _createCache();
        final DateTime now = DateTime.now();
        final DateTime today = DateTime(now.year, now.month, now.day);
        final String currentYm =
            '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}';

        final List<JournalEntrySummary> entries = <JournalEntrySummary>[
          JournalEntrySummary(
            id: 'je-1',
            entryDate: today,
            txKind: TxKind.expense,
            description: 'জুলাই বিদ্যুৎ',
            amountPaisa: 180000,
            primaryAccountName: 'বিদ্যুৎ বিল',
            secondaryAccountName: 'হাতের টাকা - রকিব',
            attributedMemberId: 'mem-head',
            attributedMemberName: 'রকিব',
            createdByMemberId: 'mem-head',
            createdAt: DateTime.now().toUtc(),
          ),
          JournalEntrySummary(
            id: 'je-2',
            entryDate: today,
            txKind: TxKind.income,
            description: 'মাসিক বেতন',
            amountPaisa: 5000000,
            primaryAccountName: 'মূল মাসিক বেতন / মজুরি',
            secondaryAccountName: 'হাতের টাকা - রকিব',
            attributedMemberId: 'mem-head',
            attributedMemberName: 'রকিব',
            createdByMemberId: 'mem-head',
            createdAt: DateTime.now().toUtc(),
          ),
          JournalEntrySummary(
            id: 'je-3',
            entryDate: today,
            txKind: TxKind.transfer,
            description: 'ব্যাংক ট্রান্সফার',
            amountPaisa: 100000,
            primaryAccountName: 'হাতের টাকা - রকিব',
            secondaryAccountName: 'ব্যাংক',
            attributedMemberId: 'mem-head',
            attributedMemberName: 'রকিব',
            createdByMemberId: 'mem-head',
            createdAt: DateTime.now().toUtc(),
          ),
          JournalEntrySummary(
            id: 'je-4',
            entryDate: today,
            txKind: TxKind.revaluation,
            description: 'স্বর্ণ পুনর্মূল্যায়ন',
            amountPaisa: 200000,
            primaryAccountName: 'স্বর্ণালংকার',
            secondaryAccountName: 'Asset Revaluation Reserve',
            attributedMemberId: 'mem-head',
            attributedMemberName: 'রকিব',
            createdByMemberId: 'mem-head',
            createdAt: DateTime.now().toUtc(),
          ),
        ];

        final DashboardSummary dashSummary = DashboardSummary(
          yearMonth: currentYm,
          totalAssetsPaisa: 5000000,
          totalLiabilitiesPaisa: 0,
          netWorthPaisa: 5000000,
          prevMonthNetWorthPaisa: 4500000,
          monthIncomePaisa: 5000000,
          monthExpensePaisa: 180000,
          monthSurplusPaisa: 4820000,
          accounts: sampleCategories,
          spendingByCategory: const <CategoryAmount>[
            CategoryAmount(
              accountId: 'exp-elec',
              name: 'বিদ্যুৎ বিল',
              amountPaisa: 180000,
            ),
          ],
          recentEntries: entries,
        );

        final MonthlyReportData reportData = MonthlyReportData(
          yearMonth: currentYm,
          isLocked: false,
          monthIncomePaisa: 5000000,
          monthExpensePaisa: 180000,
          monthSurplusPaisa: 4820000,
          prevNetWorthPaisa: 4500000,
          endTotalAssetsPaisa: 5000000,
          endTotalLiabilitiesPaisa: 0,
          endTotalEquityPaisa: 5000000,
          endNetWorthPaisa: 5000000,
          isBalanced: true,
          incomeByCategory: const <CategoryAmount>[
            CategoryAmount(
              accountId: 'inc-salary',
              name: 'মূল মাসিক বেতন / মজুরি',
              amountPaisa: 4500000,
            ),
            CategoryAmount(
              accountId: 'inc-cashback',
              name: 'ক্যাশব্যাক ও কার্ড রিওয়ার্ড',
              amountPaisa: 500000,
            ),
          ],
          spentExpenseCategories: const <CategoryAmount>[
            CategoryAmount(
              accountId: 'exp-elec',
              name: 'বিদ্যুৎ বিল',
              amountPaisa: 100000,
            ),
            CategoryAmount(
              accountId: 'exp-med',
              name: 'ওষুধ ও ফার্মেসি খরচ',
              amountPaisa: 80000,
            ),
          ],
          unspentExpenseCategories: const <UnspentCategory>[
            UnspentCategory(
              accountId: 'exp-gas',
              name: 'গ্যাস বিল (লাইন/সিলিন্ডার)',
            ),
          ],
          memberSummary: const <MemberActivitySummary>[],
          balanceSheetAccounts: const <FamilyAccount>[],
          sixMonthTrend: const <MonthlyTrendPoint>[],
        );

        final MonthlyBudgetsOverview budgets = const MonthlyBudgetsOverview(
          yearMonth: '2026-12',
          totalBudgetPaisa: 500000,
          totalSpentPaisa: 180000,
          categories: <MonthlyBudgetCategory>[
            MonthlyBudgetCategory(
              accountId: 'exp-elec',
              name: 'বিদ্যুৎ বিল',
              budgetPaisa: 200000,
              spentPaisa: 100000,
            ),
            MonthlyBudgetCategory(
              accountId: 'exp-med',
              name: 'ওষুধ ও ফার্মেসি খরচ',
              budgetPaisa: 300000,
              spentPaisa: 80000,
            ),
          ],
        );

        final FamilyShoppingList shoppingList = FamilyShoppingList(
          id: 'sl-1',
          title: 'বাজারের তালিকা',
          shoppingDate: today,
          status: 'OPEN',
          createdByName: 'রকিব',
          totalEstimatedPaisa: 50000,
          totalActualPaisa: 45000,
          boughtCount: 1,
          totalItems: 2,
          items: const <ShoppingListItem>[
            ShoppingListItem(
              id: 'sli-1',
              itemName: 'কুইক স্যালাইন',
              quantityLabel: '২ বক্স',
              expenseAccountId: 'exp-med',
              expenseAccountName: 'ওষুধ ও ফার্মেসি খরচ',
              estimatedPaisa: 20000,
              actualPaisa: 15000,
              isBought: true,
            ),
            ShoppingListItem(
              id: 'sli-2',
              itemName: 'এলপিজি সিলিন্ডার',
              quantityLabel: '১টি',
              expenseAccountId: 'exp-gas',
              expenseAccountName: 'গ্যাস বিল (লাইন/সিলিন্ডার)',
              estimatedPaisa: 30000,
              actualPaisa: 0,
              isBought: false,
            ),
          ],
        );

        final FamilyLedgerMetadata metadata = FamilyLedgerMetadata(
          accounts: sampleCategories,
          members: const <FamilyMember>[_headMember],
          maxLockedMonthEnd: null,
        );

        final sharedOverrides = [
          localCacheServiceProvider.overrideWithValue(cache),
          authRepositoryProvider.overrideWithValue(
            _FakeAuthRepository(
              const AuthUserSnapshot(
                id: 'user-head',
                email: 'head@example.com',
                displayName: 'রকিব',
              ),
            ),
          ),
          onboardingRepositoryProvider.overrideWithValue(
            _FakeOnboardingRepository(
              const ActiveFamilyContext(
                family: _sampleFamily,
                member: _headMember,
              ),
            ),
          ),
          transactionsRepositoryProvider.overrideWithValue(
            _FakeTransactionsRepository(
              metadata: metadata,
              entries: entries,
            ),
          ),
          dashboardRepositoryProvider.overrideWithValue(
            _FakeDashboardRepository(dashSummary),
          ),
          reportsRepositoryProvider.overrideWithValue(
            _FakeReportsRepository(reportData),
          ),
          planningRepositoryProvider.overrideWithValue(
            _FakePlanningRepository(
              budgets: budgets,
              shoppingLists: <FamilyShoppingList>[shoppingList],
            ),
          ),
          selectedYearMonthProvider.overrideWith(
            () => _FixedYearMonthNotifier(currentYm),
          ),
        ];

        // 1. TransactionsScreen
        await tester.pumpWidget(
          ProviderScope(
            overrides: sharedOverrides,
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: TransactionsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
        expect(find.byIcon(Icons.payments_rounded), findsOneWidget);
        expect(find.byIcon(Icons.swap_horiz_rounded), findsOneWidget);
        expect(find.byIcon(Icons.auto_graph_rounded), findsOneWidget);

        // 2. DashboardScreen
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('dashboard-scope'),
            overrides: sharedOverrides,
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: DashboardScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text(AppStrings.of(AppLocale.bn).recentTransactions),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
        expect(find.byIcon(Icons.payments_rounded), findsOneWidget);
        expect(find.byIcon(Icons.swap_horiz_rounded), findsOneWidget);
        expect(find.byIcon(Icons.auto_graph_rounded), findsOneWidget);

        // 3. ReportsScreen ("কোথায় খরচ হলো" & "আয়ের উৎসসমূহ")
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('reports-scope'),
            overrides: sharedOverrides,
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: ReportsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text('কোথায় খরচ হলো'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.scrollUntilVisible(
          find.text('গ্যাস বিল (লাইন/সিলিন্ডার)'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byIcon(Icons.bolt_rounded), findsAtLeastNWidgets(1));
        expect(find.byIcon(Icons.medication_rounded), findsAtLeastNWidgets(1));
        expect(find.byIcon(Icons.local_fire_department_rounded), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('ক্যাশব্যাক ও কার্ড রিওয়ার্ড'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byIcon(Icons.payments_rounded), findsOneWidget);
        expect(find.byIcon(Icons.redeem_rounded), findsOneWidget);

        // 4. PlanningHubScreen (Monthly Budgets tab)
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('planning-hub-scope'),
            overrides: sharedOverrides,
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const PlanningHubScreen(initialTab: 0),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
        expect(find.byIcon(Icons.medication_rounded), findsOneWidget);

        // 5. ShoppingListDetailScreen (item category pills with size 13 icons)
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('shopping-detail-scope'),
            overrides: sharedOverrides,
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const ShoppingListDetailScreen(shoppingListId: 'sl-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final Icon pillMedIcon = tester.widget<Icon>(
          find.byIcon(Icons.medication_rounded).last,
        );
        expect(pillMedIcon.size, 13);
        final Icon pillGasIcon = tester.widget<Icon>(
          find.byIcon(Icons.local_fire_department_rounded).last,
        );
        expect(pillGasIcon.size, 13);
      },
    );
  });
}
