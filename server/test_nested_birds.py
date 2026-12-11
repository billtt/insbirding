import unittest
from service import suppress_nested_birds


def bird(id, box, confidence, species='species-A'):
    x,y,w,h=box
    return dict(id=id,box=dict(x=x,y=y,width=w,height=h),detectionScore=confidence,candidates=[dict(scientificName=species,score=.9)])


class NestedBirdTests(unittest.TestCase):
    def test_tighter_reliable_box_replaces_outer_without_renumbering(self):
        outer=bird('bird-1',(0,0,1,1),.6)
        inner=bird('bird-2',(.2,.2,.3,.3),.45)
        kept,aliases=suppress_nested_birds([outer,inner])
        self.assertEqual([b['id'] for b in kept],['bird-2'])
        self.assertEqual(aliases,{'bird-1':'bird-2'})

    def test_weak_head_box_does_not_replace_whole_bird(self):
        outer=bird('bird-1',(0,0,1,1),.99)
        head=bird('bird-2',(.2,.2,.3,.3),.49)
        kept,aliases=suppress_nested_birds([outer,head])
        self.assertEqual([b['id'] for b in kept],['bird-1'])
        self.assertEqual(aliases,{'bird-2':'bird-1'})

    def test_neighboring_overlapping_birds_are_both_retained(self):
        birds=[bird('left',(0,0,.6,.6),.99),bird('right',(.4,.2,.5,.5),.95)]
        kept,aliases=suppress_nested_birds(birds)
        self.assertEqual(kept,birds);self.assertEqual(aliases,{})

    def test_different_species_inside_other_box_is_not_merged(self):
        birds=[bird('one',(0,0,1,1),.99),bird('two',(.2,.2,.3,.3),.95,'species-B')]
        kept,aliases=suppress_nested_birds(birds)
        self.assertEqual(kept,birds);self.assertEqual(aliases,{})

    def test_nested_chain_aliases_point_to_final_survivor(self):
        birds=[bird('large',(0,0,1,1),.5),bird('medium',(.1,.1,.8,.8),.7),bird('small',(.2,.2,.4,.4),.9)]
        kept,aliases=suppress_nested_birds(birds)
        self.assertEqual([b['id'] for b in kept],['small'])
        self.assertEqual(aliases,{'large':'small','medium':'small'})

    def test_empty_and_separate_birds_preserve_order(self):
        self.assertEqual(suppress_nested_birds([]),([],{}))
        birds=[bird('bird-3',(0,0,.2,.2),.8),bird('bird-8',(.7,.7,.2,.2),.8)]
        self.assertEqual(suppress_nested_birds(birds),(birds,{}))
