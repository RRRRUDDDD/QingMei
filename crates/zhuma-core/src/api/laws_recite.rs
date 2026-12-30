use zhuma_shared::{
    LawArticle, LawTreeNode, LawVersionInfo, ReciteCardItem, ReciteGraspStats, ReciteSubjectGroup,
    SujiCardItem, SujiCatalogItem, UpdateReciteCardStatusRequest,
};

use crate::client::ZhumaClient;
use crate::error::{ZhumaError, ZhumaResult};

/// Electronic statutes (`lawVersion` / `laws/listV2`), 985 recite cards, and Suji recite.
pub struct LawsReciteApi<'a> {
    client: &'a ZhumaClient,
}

impl<'a> LawsReciteApi<'a> {
    pub(crate) fn new(client: &'a ZhumaClient) -> Self {
        Self { client }
    }

    /// Checks the remote electronic statutes version (`GET /api/office/laws/lawVersion`).
    pub async fn law_version(&self) -> ZhumaResult<LawVersionInfo> {
        let version: String = self
            .client
            .get_main("/api/office/laws/lawVersion", &[])
            .await?;
        Ok(LawVersionInfo {
            version,
            updated_at: None,
            total_laws: 0,
            total_articles: 0,
        })
    }

    /// Fetches the electronic statutes catalog tree and full articles (`laws/listV2`).
    pub async fn fetch_laws_bundle(&self) -> ZhumaResult<(Vec<LawTreeNode>, Vec<LawArticle>)> {
        let _ = self.client;
        unimplemented_api("laws_recite::fetch_laws_bundle")
    }

    /// Fetches 985 recite card grasp statistics (`selectIndexGraspStatistics` / `emphasisGraspStatistics`).
    pub async fn recite_stats(&self) -> ZhumaResult<ReciteGraspStats> {
        let _ = self.client;
        unimplemented_api("laws_recite::recite_stats")
    }

    /// Lists recite card subject groups.
    pub async fn recite_subjects(&self) -> ZhumaResult<Vec<ReciteSubjectGroup>> {
        let _ = self.client;
        unimplemented_api("laws_recite::recite_subjects")
    }

    /// Lists 985 recite cards for a subject.
    pub async fn recite_cards(&self, subject_id: &str) -> ZhumaResult<Vec<ReciteCardItem>> {
        let _ = (self.client, subject_id);
        unimplemented_api("laws_recite::recite_cards")
    }

    /// Updates mastery status or importance flag on a recite card.
    pub async fn update_recite_card(
        &self,
        request: &UpdateReciteCardStatusRequest,
    ) -> ZhumaResult<()> {
        let _ = (self.client, request);
        unimplemented_api("laws_recite::update_recite_card")
    }

    /// Lists Suji quick-memory catalog nodes.
    pub async fn suji_catalog(&self) -> ZhumaResult<Vec<SujiCatalogItem>> {
        let _ = self.client;
        unimplemented_api("laws_recite::suji_catalog")
    }

    /// Fetches Suji quick-memory items for a catalog node.
    pub async fn suji_cards(&self, catalog_id: &str) -> ZhumaResult<Vec<SujiCardItem>> {
        let _ = (self.client, catalog_id);
        unimplemented_api("laws_recite::suji_cards")
    }
}

fn unimplemented_api<T>(name: &str) -> ZhumaResult<T> {
    Err(ZhumaError::Api {
        status: 501,
        code: Some("NOT_IMPLEMENTED".into()),
        message: format!("{name} will be implemented in Stage 2"),
        trace_id: None,
    })
}
