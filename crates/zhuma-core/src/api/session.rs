use serde::Deserialize;
use zhuma_shared::{AuthSessionInfo, BusinessType, NavbarExpressInfo, NavbarShortcutItem};

use crate::client::ZhumaClient;
use crate::error::ZhumaResult;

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
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_string")]
    title: String,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    documents: Option<String>,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    front_color: Option<String>,
    days: Option<i64>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawNavbarItem {
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_string")]
    title: String,
    #[serde(default)]
    idx: i32,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    cover_url: Option<String>,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_string")]
    link_url: String,
    #[serde(default, deserialize_with = "zhuma_shared::flex::de_flex_opt_string")]
    open_by: Option<String>,
}

/// Session validation, business-type switching (Fakao 104 / Fashuo 90), and navbar countdown.
pub struct SessionApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> SessionApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Public health/grey-release probe (`GET /api/office/userLogin/isGrey`).
    pub async fn is_grey(&self) -> ZhumaResult<i32> {
        self.client.is_grey().await
    }

    /// Probes session liveness (`getSimpleUserByTokenV2`) and returns the current session info.
    pub async fn check_session(&self) -> ZhumaResult<AuthSessionInfo> {
        self.client.check_session().await
    }

    /// Fetches the user's currently selected business type (`selectBusinessV2`).
    pub async fn current_business_type(&self) -> ZhumaResult<BusinessType> {
        self.client.fetch_business_type().await
    }

    /// Switches the active business type (`businessType/insert`).
    pub async fn switch_business_type(&self, business_type: BusinessType) -> ZhumaResult<()> {
        self.client.switch_business_type(business_type).await
    }

    /// Fetches the exam countdown banner / motivational motto from CDN (`getNavbarExpressV2`).
    pub async fn navbar_express(
        &self,
        business_type: BusinessType,
    ) -> ZhumaResult<NavbarExpressInfo> {
        let (ad_location, legal_q_type) = match business_type {
            BusinessType::Fakao => ("07", "0"),
            BusinessType::Fashuo => ("08", ""),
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
            exam_date: None,
            countdown_days: express.and_then(|e| e.days),
            shortcuts,
        })
    }
}
