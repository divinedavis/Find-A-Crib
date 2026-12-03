#!/usr/bin/env python3
"""The App Store listing in New York's other big languages (owner,
2026-10-13: "lets support multiple languages").

Spanish, Chinese (Simplified and Traditional), Russian and Korean — the
largest non-English languages among NYC renters that the App Store
supports (Bengali and Haitian Creole are NYC top-ten languages but not App
Store locales). English stays in asc_metadata.py.

    ~/.venvs/dhcr-map/bin/python scripts/asc_localizations.py          # dry run: lengths only
    ~/.venvs/dhcr-map/bin/python scripts/asc_localizations.py --apply  # write to the editable version

Apple only accepts these on an editable (PREPARE_FOR_SUBMISSION) version
and app info, so --apply runs as part of the next App Store submission.
Limits: name 30, subtitle 30, keywords 100 (comma-separated, no spaces
needed), promotional text 170, description 4000.
"""
import sys

LOCALES = {
    "es-MX": {
        "subtitle": "Rentas estabilizadas en NYC",
        "keywords": "renta estabilizada,apartamentos,nueva york,lotería de vivienda,section 8,vivienda asequible,brooklyn",
        "promo": "Los edificios de renta estabilizada de Nueva York en un mapa, las loterías de vivienda abiertas y herramientas para inquilinos: reparaciones, aumentos y tus derechos.",
        "description": """Find A Crib muestra en un mapa los edificios donde la renta está limitada por ley en Nueva York, Los Ángeles, San Francisco y Washington DC, usando el registro público de cada ciudad.

EN NUEVA YORK
- Los 47,000 edificios de renta estabilizada del registro de NYS HCR
- Las loterías de vivienda abiertas, con límites de ingresos, fechas límite y un enlace directo para aplicar
- Edificios que aceptan Section 8 y CityFHEPS
- El historial de cada edificio: violaciones abiertas de HPD, chinches y ratas, y quién lo administra

¿YA TIENES DÓNDE VIVIR?
- Pide una reparación: lo que exige la ley de NYC y una carta lista para enviar a tu casero
- ¿Es legal mi aumento de renta? Revisa las pautas del Rent Guidelines Board y la ley Good Cause
- Conoce tus derechos como inquilino, en palabras sencillas

FIND A CRIB PLUS
Alertas en tiempo real cuando abre una lotería, búsqueda en tus propias palabras, revisión de contrato, el Renewal coach y sin anuncios. El primer mes va por nuestra cuenta; después, $4.99 al mes, cobrado a tu cuenta de Apple y renovado automáticamente salvo que lo canceles al menos 24 horas antes del fin del periodo.
Términos de uso (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacidad: https://findacrib.com/privacy/

Find A Crib es una herramienta informativa e independiente. No es un corredor, no publica apartamentos y no cobra comisiones. La información general sobre leyes no es asesoría legal.""",
    },
    "zh-Hans": {
        "subtitle": "纽约租金稳定公寓地图",
        "keywords": "租金稳定,纽约租房,公寓,住房抽签,廉租房,第八类住房,布鲁克林,法拉盛,皇后区",
        "promo": "纽约所有租金稳定楼宇一图尽览，开放中的住房抽签，以及租户工具：报修、涨租是否合法、了解你的权利。",
        "description": """Find A Crib 根据各城市的公开登记，在地图上标出纽约、洛杉矶、旧金山和华盛顿特区法律限制租金的楼宇。

在纽约
- 纽约州 HCR 登记的全部 47,000 栋租金稳定楼宇
- 正在开放的住房抽签：收入限制、截止日期和直接申请链接
- 接受 Section 8 和 CityFHEPS 住房券的楼宇
- 每栋楼的记录：HPD 未结违规、臭虫和老鼠记录，以及管理方

已经有住处了？
- 报修：纽约法律的要求，以及一封可直接寄给房东的信
- 涨租合法吗？对照租金指导委员会 (RGB) 标准和 Good Cause 法
- 用浅显的语言了解你作为租户的权利

FIND A CRIB PLUS
住房抽签实时提醒、自然语言搜索、租约审核、续租助手 (Renewal coach)，并且无广告。新订阅首月免费，之后每月 $4.99，从你的 Apple 账户扣款，除非在当期结束前至少 24 小时取消，否则自动续订。
使用条款 (EULA)：https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
隐私政策：https://findacrib.com/privacy/

Find A Crib 是独立的信息工具，不是中介，不发布房源，不收取任何费用。法律信息仅供参考，不构成法律建议。""",
    },
    "zh-Hant": {
        "subtitle": "紐約租金穩定公寓地圖",
        "keywords": "租金穩定,紐約租屋,公寓,住房抽籤,平價住房,第八類住房,布魯克林,法拉盛,皇后區",
        "promo": "紐約所有租金穩定大樓一圖盡覽，開放中的住房抽籤，以及租戶工具：報修、漲租是否合法、了解你的權利。",
        "description": """Find A Crib 根據各城市的公開登記，在地圖上標出紐約、洛杉磯、舊金山和華盛頓特區法律限制租金的大樓。

在紐約
- 紐約州 HCR 登記的全部 47,000 棟租金穩定大樓
- 正在開放的住房抽籤：收入限制、截止日期和直接申請連結
- 接受 Section 8 和 CityFHEPS 住房券的大樓
- 每棟樓的紀錄：HPD 未結違規、臭蟲和老鼠紀錄，以及管理方

已經有住處了？
- 報修：紐約法律的要求，以及一封可直接寄給房東的信
- 漲租合法嗎？對照租金指導委員會 (RGB) 標準和 Good Cause 法
- 用淺白的語言了解你作為租戶的權利

FIND A CRIB PLUS
住房抽籤即時提醒、自然語言搜尋、租約審核、續租助手 (Renewal coach)，而且沒有廣告。新訂閱首月免費，之後每月 $4.99，從你的 Apple 帳號扣款，除非在當期結束前至少 24 小時取消，否則自動續訂。
使用條款 (EULA)：https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
隱私權政策：https://findacrib.com/privacy/

Find A Crib 是獨立的資訊工具，不是仲介，不刊登房源，不收取任何費用。法律資訊僅供參考，不構成法律建議。""",
    },
    "ru": {
        "subtitle": "Регулируемая аренда в NYC",
        "keywords": "аренда,нью-йорк,квартира,rent stabilized,лотерея жилья,section 8,бруклин,брайтон,доступное жильё",
        "promo": "Все дома с регулируемой арендой Нью-Йорка на одной карте, открытые жилищные лотереи и инструменты для жильцов: ремонт, законность повышения аренды, ваши права.",
        "description": """Find A Crib показывает на карте дома, где арендная плата ограничена законом, в Нью-Йорке, Лос-Анджелесе, Сан-Франциско и Вашингтоне — по открытым реестрам каждого города.

В НЬЮ-ЙОРКЕ
- Все 47 000 домов с регулируемой арендой (rent stabilized) из реестра NYS HCR
- Открытые жилищные лотереи: лимиты дохода, сроки и прямая ссылка для заявки
- Дома, принимающие ваучеры Section 8 и CityFHEPS
- История каждого дома: открытые нарушения HPD, клопы и крысы, кто управляет домом

УЖЕ ЕСТЬ ЖИЛЬЁ?
- Ремонт: что требует закон Нью-Йорка, и готовое письмо арендодателю
- Законно ли повышение аренды? Проверка по нормам Rent Guidelines Board и закону Good Cause
- Ваши права как арендатора — простыми словами

FIND A CRIB PLUS
Мгновенные уведомления о лотереях, поиск обычными словами, проверка договора аренды, Renewal coach и никакой рекламы. Первый месяц — за наш счёт, затем $4.99 в месяц со списанием с вашей учётной записи Apple и автоматическим продлением, если не отменить подписку минимум за 24 часа до конца периода.
Условия использования (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Конфиденциальность: https://findacrib.com/privacy/

Find A Crib — независимый информационный сервис. Это не брокер: мы не публикуем объявления и не берём комиссий. Общая информация о законах не является юридической консультацией.""",
    },
    "ko": {
        "subtitle": "뉴욕 렌트 안정화 아파트 지도",
        "keywords": "렌트 안정화,뉴욕 아파트,렌트,하우징 로터리,저렴한 주택,섹션8,플러싱,퀸즈,브루클린",
        "promo": "뉴욕의 모든 렌트 안정화 건물을 한 지도에, 진행 중인 하우징 로터리, 그리고 세입자 도구: 수리 요청, 렌트 인상 합법 여부, 세입자 권리.",
        "description": """Find A Crib은 각 도시의 공공 등록부를 바탕으로 뉴욕, 로스앤젤레스, 샌프란시스코, 워싱턴 DC에서 법으로 렌트가 제한된 건물을 지도에 보여줍니다.

뉴욕에서는
- NYS HCR 등록부의 렌트 안정화 건물 47,000곳 전체
- 진행 중인 하우징 로터리: 소득 기준, 마감일, 바로 신청할 수 있는 링크
- Section 8 및 CityFHEPS 바우처를 받는 건물
- 건물별 기록: HPD 미해결 위반, 빈대·쥐 기록, 관리 회사

이미 집이 있다면?
- 수리 요청: 뉴욕 법이 요구하는 것과 집주인에게 보낼 편지
- 렌트 인상이 합법인가요? Rent Guidelines Board 기준과 Good Cause 법으로 확인
- 세입자로서의 권리를 쉬운 말로

FIND A CRIB PLUS
로터리 실시간 알림, 일상 언어 검색, 임대 계약서 검토, Renewal coach, 광고 없음. 첫 달은 무료이며, 이후 월 $4.99가 Apple 계정으로 청구되고 기간 종료 최소 24시간 전에 취소하지 않으면 자동 갱신됩니다.
이용 약관 (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
개인정보 처리방침: https://findacrib.com/privacy/

Find A Crib은 독립적인 정보 도구입니다. 중개인이 아니며, 매물을 올리지 않고, 수수료를 받지 않습니다. 법률 정보는 일반 정보이며 법률 자문이 아닙니다.""",
    },
}

LIMITS = {"subtitle": 30, "keywords": 100, "promo": 170, "description": 4000}


def check():
    bad = []
    for loc, f in LOCALES.items():
        for k, n in LIMITS.items():
            if len(f[k]) > n:
                bad.append(f"{loc} {k}: {len(f[k])} > {n}")
    return bad


def apply():
    """Create or update each locale on the editable version and app info."""
    import asc_metadata as M
    M.refuse_if_frozen()
    cfg = M.load_config(); asc = M.ASC(cfg)
    ids = M.resolve(asc, cfg["ASC_APP_ID"])
    vlocs = {r["attributes"]["locale"]: r["id"] for r in asc.get(f"/appStoreVersions/{ids['version']}/appStoreVersionLocalizations")["data"]}
    ilocs = {r["attributes"]["locale"]: r["id"] for r in asc.get(f"/appInfos/{ids['info']}/appInfoLocalizations")["data"]}
    for loc, f in LOCALES.items():
        va = {"description": f["description"], "keywords": f["keywords"], "promotionalText": f["promo"],
              "marketingUrl": M.SITE, "supportUrl": M.SUPPORT}
        if ids["version_string"] != "1.0":
            va["whatsNew"] = M.as_paragraphs(f.get("whats_new") or WHATS_NEW[loc])
        if loc in vlocs:
            asc.patch(f"/appStoreVersionLocalizations/{vlocs[loc]}", {"data": {"type": "appStoreVersionLocalizations", "id": vlocs[loc], "attributes": va}})
        else:
            asc.post("/appStoreVersionLocalizations", {"data": {"type": "appStoreVersionLocalizations", "attributes": dict(va, locale=loc),
                     "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": ids["version"]}}}}})
        # Adding a version language makes Apple create the app-info row for
        # it too, so look again before deciding to create one.
        ilocs = {r["attributes"]["locale"]: r["id"] for r in asc.get(f"/appInfos/{ids['info']}/appInfoLocalizations")["data"]}
        ia = {"name": "Find A Crib", "subtitle": f["subtitle"], "privacyPolicyUrl": M.PRIVACY}
        if loc in ilocs:
            asc.patch(f"/appInfoLocalizations/{ilocs[loc]}", {"data": {"type": "appInfoLocalizations", "id": ilocs[loc], "attributes": ia}})
        else:
            asc.post("/appInfoLocalizations", {"data": {"type": "appInfoLocalizations", "attributes": dict(ia, locale=loc),
                     "relationships": {"appInfo": {"data": {"type": "appInfos", "id": ids["info"]}}}}})
        print(f"    {loc}: listing + subtitle")


WHATS_NEW = {
    "es-MX": """Un nuevo Perfil: activa o desactiva ahí mismo las alertas de loterías y re-rentas, con un diseño más limpio.

Desliza hacia abajo la página de una re-renta o lotería para guardarla. Tus anuncios guardados están en Mi actividad.

Las loterías ahora muestran quién puede aplicar según el tamaño del hogar, igual que las re-rentas, y recuerdan el tamaño de tu hogar.

Las páginas de anuncios tienen un nuevo menú con Indicaciones en Apple Maps.

Tu Casa: filtra los reportes de delitos cerca de ti y las llamadas al 311 de tu edificio, y ve cuáles siguen abiertas.

Al tocar una alerta se abre ese anuncio en la app, y las solicitudes que puedes descargar están a un toque.

Además, otras mejoras.""",
    "zh-Hans": """全新的“个人资料”页：可在此直接开启或关闭抽签和转租房源提醒，界面更简洁。

在转租或抽签页面向下拉即可收藏。收藏的房源在“我的动态”中。

抽签页面现在会按家庭人数显示谁可以申请，与转租房源相同，并会记住你的家庭人数。

房源页面新增菜单，可在 Apple 地图中查看路线。

我的住所：可筛选附近的犯罪报告和你所在楼宇的 311 投诉，并查看哪些仍未处理。

点按提醒会在 App 中打开该房源，可下载的申请表一点即达。

另有其他改进。""",
    "zh-Hant": """全新的「個人資料」頁：可在此直接開啟或關閉抽籤和轉租房源提醒，介面更簡潔。

在轉租或抽籤頁面向下拉即可收藏。收藏的房源在「我的動態」中。

抽籤頁面現在會依家庭人數顯示誰可以申請，與轉租房源相同，並會記住你的家庭人數。

房源頁面新增選單，可在 Apple 地圖中查看路線。

我的住所：可篩選附近的犯罪報告和你所在大樓的 311 投訴，並查看哪些仍未處理。

點按提醒會在 App 中打開該房源，可下載的申請表一點即達。

另有其他改進。""",
    "ru": """Новый профиль: включайте и выключайте уведомления о лотереях и повторной аренде прямо там, в более чистом оформлении.

Потяните страницу квартиры или лотереи вниз, чтобы сохранить её. Сохранённые объявления — в разделе «Мои действия».

Лотереи теперь показывают, кто может подать заявку, по размеру семьи — так же, как повторная аренда, — и запоминают размер вашей семьи.

На страницах объявлений появилось новое меню с маршрутом в Apple Maps.

Ваш дом: фильтруйте сообщения о преступлениях рядом и обращения в 311 по вашему зданию и смотрите, какие из них ещё открыты.

Нажатие на уведомление открывает объявление в приложении, а формы заявок для скачивания — в одно касание.

А также другие улучшения.""",
    "ko": """새로워진 프로필: 추첨 및 재임대 알림을 바로 그곳에서 켜고 끌 수 있으며, 더 깔끔해졌습니다.

재임대나 추첨 페이지를 아래로 당기면 저장됩니다. 저장한 매물은 내 활동에 있습니다.

이제 추첨에서도 재임대와 같이 가구 인원별로 누가 신청할 수 있는지 보여 주며, 가구 인원을 기억합니다.

매물 페이지에 Apple 지도 길찾기가 있는 새 메뉴가 생겼습니다.

내 집: 근처 범죄 신고와 건물의 311 민원을 필터링하고, 아직 처리 중인 민원을 확인하세요.

알림을 누르면 앱에서 해당 매물이 열리며, 다운로드할 수 있는 신청서도 한 번에 열 수 있습니다.

그 밖의 개선 사항도 있습니다.""",
}



if __name__ == "__main__":
    problems = check()
    for loc, f in LOCALES.items():
        print(f"{loc:8} subtitle {len(f['subtitle']):>3}/30  keywords {len(f['keywords']):>3}/100  promo {len(f['promo']):>3}/170  description {len(f['description']):>4}/4000")
    if problems:
        sys.exit("over the limit:\n  " + "\n  ".join(problems))
    if "--apply" in sys.argv:
        apply()
