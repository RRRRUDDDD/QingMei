use serde::Deserialize;
use serde_json::json;
use qingmei_shared::{AuthSessionInfo, BusinessType, NavbarExpressInfo, NavbarShortcutItem};

use crate::client::QingMeiClient;
use crate::error::QingMeiResult;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawBusinessItem {
    #[serde(alias = "id", deserialize_with = "qingmei_shared::flex::de_flex_i32")]
    business_type_id: i32,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNavbarExpressData {
    express: Option<RawExpressBanner>,
    #[serde(default)]
    navbar: Vec<RawNavbarItem>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawExpressBanner {
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    title: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    documents: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    front_color: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_i64")]
    days: Option<i64>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    exam_date: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNavbarItem {
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    title: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_i32")]
    idx: i32,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    cover_url: Option<String>,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_string")]
    link_url: String,
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    open_by: Option<String>,
}

/// Session validation, business-type switching (Fakao 104 / Fashuo 90), and navbar countdown.
pub struct SessionApi<'a> {
    client: &'a QingMeiClient,
}

impl<'a> SessionApi<'a> {
    pub(crate) fn new(client: &'a QingMeiClient) -> Self {
        Self { client }
    }

    /// Public health/grey-release probe (`GET /api/office/userLogin/isGrey`).
    pub async fn is_grey(&self) -> QingMeiResult<i32> {
        self.client.is_grey().await
    }

    /// Probes session liveness (`getSimpleUserByTokenV2`) and returns the current session info.
    pub async fn check_session(&self) -> QingMeiResult<AuthSessionInfo> {
        self.client.check_session().await
    }

    /// Fetches the user's ordered business types (`GET /api/office/student/businessType/selectBusinessV2`).
    ///
    /// The first element represents the currently active exam type (Fakao 104 or Fashuo 90).
    pub async fn business_types(&self) -> QingMeiResult<Vec<BusinessType>> {
        let list: Vec<RawBusinessItem> = self
            .client
            .get_main(
                "/api/office/student/businessType/selectBusinessV2",
                &[("moduleId", "02,03".to_owned()), ("type", "0".to_owned())],
            )
            .await?;

        let mut mapped: Vec<BusinessType> = list
            .into_iter()
            .filter_map(|item| BusinessType::from_id(item.business_type_id))
            .collect();
        if mapped.is_empty() {
            mapped.push(BusinessType::Fakao);
        }
        if let Some(&active) = mapped.first() {
            if let Some(mut creds) = self.client.session_store().load()? {
                creds.business_type = active;
                let _ = self.client.session_store().save(&creds);
            }
        }
        Ok(mapped)
    }

    /// Queries available question-bank business types (`POST /api/office/question/businesstype/list`).
    pub async fn question_business_types(&self) -> QingMeiResult<Vec<BusinessType>> {
        let list: Vec<RawBusinessItem> = self
            .client
            .post_main(
                "/api/office/question/businesstype/list",
                &json!({ "moudleId": "02,03", "platform": "00" }),
            )
            .await?;
        Ok(list
            .into_iter()
            .filter_map(|item| BusinessType::from_id(item.business_type_id))
            .collect())
    }

    /// Fetches the user's currently selected business type (`selectBusinessV2`).
    pub async fn current_business_type(&self) -> QingMeiResult<BusinessType> {
        self.client.fetch_business_type().await
    }

    /// Switches the active business type (`businessType/insert`).
    pub async fn switch_business_type(&self, business_type: BusinessType) -> QingMeiResult<()> {
        self.client.switch_business_type(business_type).await
    }

    /// Fetches the exam countdown banner / motivational motto from CDN (`getNavbarExpressV2`).
    pub async fn navbar_express(
        &self,
        business_type: BusinessType,
    ) -> QingMeiResult<NavbarExpressInfo> {
        self.navbar_express_with_options(business_type, "07", false)
            .await
    }

    /// Fetches `getNavbarExpressV2` with explicit `adLocation` (`"07"` home / `"08"` question bank)
    /// and subjective flag (`legalQuestionType = 1` for Fakao subjective).
    pub async fn navbar_express_with_options(
        &self,
        business_type: BusinessType,
        ad_location: &str,
        is_subjective: bool,
    ) -> QingMeiResult<NavbarExpressInfo> {
        let legal_q_type = match business_type {
            BusinessType::Fakao => {
                if is_subjective {
                    "1"
                } else {
                    "0"
                }
            }
            BusinessType::Fashuo => "",
        };
        let raw: RawNavbarExpressData = self
            .client
            .get_cdn(
                "/api/office/p3/module/show/getNavbarExpressV2",
                &[
                    ("platform", "zhuma".to_owned()),
                    ("businessTypeId", business_type.id().to_string()),
                    ("adLocation", ad_location.to_owned()),
                    ("legalQuestionType", legal_q_type.to_owned()),
                ],
            )
            .await?;

        let express = raw.express;
        let shortcuts = raw
            .navbar
            .into_iter()
            .map(|n| NavbarShortcutItem {
                title: n.title,
                idx: n.idx,
                cover_url: n.cover_url,
                link_url: n.link_url,
                open_by: n.open_by,
            })
            .collect();

        Ok(NavbarExpressInfo {
            business_type,
            title: express
                .as_ref()
                .map(|e| e.title.clone())
                .unwrap_or_default(),
            motto: express.as_ref().and_then(|e| e.documents.clone()),
            front_color: express.as_ref().and_then(|e| e.front_color.clone()),
            exam_date: express.as_ref().and_then(|e| e.exam_date.clone()),
            countdown_days: express.and_then(|e| e.days),
            shortcuts,
        })
    }
}
